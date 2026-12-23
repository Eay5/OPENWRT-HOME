#!/bin/sh
# SQM CAKE 队列延迟/丢包与 WAN 带宽周期采样日志脚本（供后续精准调优 CAKE）
# 每 10 分钟由 cron 执行一次，持久化至 /etc/vnstat/cake-traffic.log（最多保留 1008 条 = 7 天，约 120 KB）

LOG_DIR="/etc/vnstat"
LOG_FILE="${LOG_DIR}/cake-traffic.log"
STATE_FILE="/tmp/cake-traffic-logger.state"
MAX_LINES=1008

# 自动定位 CAKE 所在接口（优先 pppoe-wan，其次 eth0）
WAN_IF="$(uci -q get sqm.eth1.interface 2>/dev/null || echo pppoe-wan)"
[ -d "/sys/class/net/${WAN_IF}" ] || WAN_IF="pppoe-wan"
[ -d "/sys/class/net/${WAN_IF}" ] || exit 0

mkdir -p "$LOG_DIR"

now_ts="$(date +%s)"
now_str="$(date '+%Y-%m-%d %H:%M')"
rx_now="$(cat "/sys/class/net/${WAN_IF}/statistics/rx_bytes" 2>/dev/null || echo 0)"
tx_now="$(cat "/sys/class/net/${WAN_IF}/statistics/tx_bytes" 2>/dev/null || echo 0)"

# 采集 CAKE 实时统计（Bulk / Best Effort / Video / Voice）
tc_out="$(tc -s qdisc show dev "$WAN_IF" 2>/dev/null || true)"
echo "$tc_out" | grep -q 'qdisc cake' || exit 0

eval "$(echo "$tc_out" | awk '
BEGIN {
	bw="-"; mem="-"; over=0;
	b_av="-"; b_pk="-"; b_dr=0; b_mk=0;
	be_av="-"; be_pk="-"; be_dr=0;
	vi_av="-"; vi_dr=0;
	vo_av="-"; vo_dr=0;
	ack_dr=0;
}
/qdisc cake/ {
	for (i = 1; i <= NF; i++) {
		if ($i == "bandwidth" && (i+1) <= NF) bw = $(i+1)
	}
}
/overlimits/ {
	for (i = 1; i <= NF; i++) {
		if ($i == "overlimits" && (i+1) <= NF) over = $(i+1) + 0
	}
}
/memory used:/ {
	mem = $3
}
/^[[:space:]]*pk_delay/ { b_pk = $2; be_pk = $3 }
/^[[:space:]]*av_delay/ { b_av = $2; be_av = $3; vi_av = $4; vo_av = $5 }
/^[[:space:]]*drops/    { b_dr = $2 + 0; be_dr = $3 + 0; vi_dr = $4 + 0; vo_dr = $5 + 0 }
/^[[:space:]]*marks/    { b_mk = $2 + 0 }
/^[[:space:]]*ack_drop/ { ack_dr = ($2 + 0) + ($3 + 0) + ($4 + 0) + ($5 + 0) }
END {
	printf "c_bw=\"%s\" c_mem=\"%s\" c_over=\"%s\" b_av=\"%s\" b_pk=\"%s\" b_dr=\"%s\" b_mk=\"%s\" be_av=\"%s\" be_pk=\"%s\" be_dr=\"%s\" vi_av=\"%s\" vi_dr=\"%s\" vo_av=\"%s\" vo_dr=\"%s\" ack_dr=\"%s\"\n",
		bw, mem, over, b_av, b_pk, b_dr, b_mk, be_av, be_pk, be_dr, vi_av, vi_dr, vo_av, vo_dr, ack_dr
}
')"

prev_ts=0; prev_rx=0; prev_tx=0; prev_b_dr=0; prev_b_mk=0; prev_be_dr=0; prev_vi_dr=0; prev_vo_dr=0; prev_ack_dr=0; prev_over=0
[ -f "$STATE_FILE" ] && . "$STATE_FILE" 2>/dev/null || true

# 保存本次快照供下个周期计算增量
cat > "$STATE_FILE" << EOF
prev_ts=${now_ts}
prev_rx=${rx_now}
prev_tx=${tx_now}
prev_b_dr=${b_dr}
prev_b_mk=${b_mk}
prev_be_dr=${be_dr}
prev_vi_dr=${vi_dr}
prev_vo_dr=${vo_dr}
prev_ack_dr=${ack_dr}
prev_over=${c_over}
EOF

# 首次运行或重启/重拨后只建基线，不写入异常跳变值
dt=$((now_ts - prev_ts))
if [ "$prev_ts" -eq 0 ] || [ "$dt" -le 0 ] || [ "$dt" -gt 7200 ]; then
	exit 0
fi

calc_delta() {
	local cur="$1" old="$2"
	if [ "$cur" -ge "$old" ] 2>/dev/null; then
		echo $((cur - old))
	else
		echo "$cur"
	fi
}

rx_mbps="$(awk -v c="$rx_now" -v o="$prev_rx" -v t="$dt" 'BEGIN { d = (c >= o) ? (c - o) : c; printf "%.1f", (d * 8) / (t * 1000000) }')"
tx_mbps="$(awk -v c="$tx_now" -v o="$prev_tx" -v t="$dt" 'BEGIN { d = (c >= o) ? (c - o) : c; printf "%.1f", (d * 8) / (t * 1000000) }')"
d_b_dr="$(calc_delta "$b_dr" "$prev_b_dr")"
d_b_mk="$(calc_delta "$b_mk" "$prev_b_mk")"
d_be_dr="$(calc_delta "$be_dr" "$prev_be_dr")"
d_vi_dr="$(calc_delta "$vi_dr" "$prev_vi_dr")"
d_vo_dr="$(calc_delta "$vo_dr" "$prev_vo_dr")"
d_ack_dr="$(calc_delta "$ack_dr" "$prev_ack_dr")"

if [ ! -s "$LOG_FILE" ]; then
	printf '%s\n' "Time             | RX/TX(Mbps)   | BW      | Bulk(av/pk/drp/ecn)             | BE(av/pk/drp)         | Vid(av/drp)  | Voi(av/drp)  | AckDrp | Mem" > "$LOG_FILE"
fi

printf '%-16s | %5s / %-5s | %-7s | %6s/%-6s/%-7s/%-7s | %6s/%-6s/%-5s | %6s/%-5s | %6s/%-5s | %-6s | %s\n' \
	"$now_str" "$rx_mbps" "$tx_mbps" "$c_bw" \
	"$b_av" "$b_pk" "$d_b_dr" "$d_b_mk" \
	"$be_av" "$be_pk" "$d_be_dr" \
	"$vi_av" "$d_vi_dr" \
	"$vo_av" "$d_vo_dr" \
	"$d_ack_dr" "$c_mem" >> "$LOG_FILE"

# 滚动截断，保留表头 + 最近 7 天 (1008 条)
line_cnt="$(wc -l < "$LOG_FILE" 2>/dev/null || echo 0)"
if [ "$line_cnt" -gt $((MAX_LINES + 50)) ]; then
	{
		head -n 1 "$LOG_FILE"
		tail -n "$MAX_LINES" "$LOG_FILE"
	} > "${LOG_FILE}.tmp" && mv -f "${LOG_FILE}.tmp" "$LOG_FILE"
fi
