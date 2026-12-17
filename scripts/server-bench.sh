#!/usr/bin/env bash
# Quick server inventory + lightweight benchmark for picking a cloud plan.
# Read-only by default; disk/network tests are opt-in.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC1091
. "$SCRIPT_DIR/../lib/common.sh"

DO_DISK=0
DO_NETWORK=0
SHOW_IP=1
OUTPUT=""

usage() {
  cat <<'EOF'
用法: ./scripts/server-bench.sh [选项]

选项:
  --disk       额外做 256MB 磁盘顺序写测试（临时文件，测完删除）
  --network    额外测到阿里云/腾讯云镜像站与 GitHub 的延迟
  --no-ip      不查询公网 IP
  --output <文件>  同时把报告保存到文件
  -h, --help   显示帮助

默认只读系统信息并做约 2 秒 CPU 小测，不需要 root，不改动系统。
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --disk) DO_DISK=1 ;;
    --network) DO_NETWORK=1 ;;
    --no-ip) SHOW_IP=0 ;;
    --output) OUTPUT="${2:-}"; shift ;;
    -h|--help) usage; exit 0 ;;
    *) die "未知参数: $1（用 --help 查看用法）" ;;
  esac
  shift
done

report() {
  detect_os
  echo "================ 服务器体检报告 ================"
  echo "时间:     $(date '+%Y-%m-%d %H:%M:%S %Z')"
  echo "系统:     $OS_PRETTY"
  echo "内核:     $(uname -r) ($(uname -m))"
  if command_exists systemd-detect-virt; then
    echo "虚拟化:   $(systemd-detect-virt 2>/dev/null || echo 未知)"
  fi
  [ "$SHOW_IP" = "1" ] && echo "公网 IP:  $(public_ip)"
  echo "运行时长: $(uptime -p 2>/dev/null || uptime)"

  echo
  echo "---- CPU ----"
  cpu_model="$(awk -F: '/model name/{gsub(/^ +/,"",$2); print $2; exit}' /proc/cpuinfo 2>/dev/null)"
  echo "型号: ${cpu_model:-未知}"
  echo "核数: $(nproc 2>/dev/null || grep -c '^processor' /proc/cpuinfo) 核"
  echo "负载: $(awk '{print $1, $2, $3}' /proc/loadavg 2>/dev/null)（1/5/15 分钟）"

  # ~2s single-core arithmetic loop as a rough yardstick.
  start_ns="$(date +%s%N)"
  awk 'BEGIN{s=0; for(i=1;i<=30000000;i++){s+=i%7} print s}' >/dev/null
  end_ns="$(date +%s%N)"
  cpu_ms=$(( (end_ns - start_ns) / 1000000 ))
  echo "单核小测: 3000 万次循环耗时 ${cpu_ms} ms（越小越快，仅供同机型粗比）"

  echo
  echo "---- 内存 ----"
  free -h 2>/dev/null || awk '/MemTotal|MemAvailable|SwapTotal/{print}' /proc/meminfo
  mem_gb="$(awk '/MemTotal/{printf "%.1f", $2/1024/1024}' /proc/meminfo 2>/dev/null)"

  echo
  echo "---- 磁盘 ----"
  df -h / /var 2>/dev/null | awk '!seen[$6]++'
  if [ "$DO_DISK" = "1" ]; then
    tmp_file="$(mktemp /tmp/bench-disk.XXXXXX)"
    echo "顺序写 256MB 测试中 ..."
    dd if=/dev/zero of="$tmp_file" bs=1M count=256 conv=fdatasync 2>&1 | tail -n 1
    rm -f "$tmp_file"
  fi

  if [ "$DO_NETWORK" = "1" ]; then
    echo
    echo "---- 网络延迟（ping 3 次取平均）----"
    for host in mirrors.aliyun.com mirrors.cloud.tencent.com github.com; do
      if command_exists ping; then
        avg="$(ping -c 3 -W 2 "$host" 2>/dev/null \
          | awk -F/ '/rtt|round-trip/{print $(NF-1)}')"
        echo "$host: ${avg:-不通} ms"
      else
        echo "$host: 系统无 ping 命令，跳过"
        break
      fi
    done
  fi

  echo
  echo "---- 选型参考（按当前内存 ${mem_gb:-?} GB）----"
  awk -v m="${mem_gb:-0}" 'BEGIN{
    if (m < 1.5)      print "适合: 静态站、轻量反向代理、小工具。WordPress/Docker 多容器会吃紧，建议升到 2GB+。";
    else if (m < 3.5) print "适合: WordPress、单机 Docker 若干容器、个人博客/小站。数据库与站点同机没问题。";
    else if (m < 7.5) print "适合: 多站点、带数据库的中型应用、CI 构建。注意带宽与磁盘 IOPS 是否跟得上。";
    else              print "适合: 较大流量应用、多服务编排。选型瓶颈通常转为带宽、磁盘与可用区。";
  }'
  echo "提醒: 轻量服务器看续费价与带宽口径，别只看首年价；新客资格一个实名只有一次。"
  echo "================================================"
}

if [ -n "$OUTPUT" ]; then
  report | tee "$OUTPUT"
  log "报告已保存到 $OUTPUT"
else
  report
fi
