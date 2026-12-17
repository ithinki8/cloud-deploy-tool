#!/usr/bin/env bash
# Interactive entry point. Each action delegates to scripts/*.sh,
# which can also be run directly with flags (see README).
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

usage() {
  cat <<'EOF'
用法: sudo ./setup.sh

交互菜单:
  1) 安装 Docker + Compose
  2) 创建 nginx 静态站
  3) 发布静态站（目录/压缩包/git）
  4) 部署 WordPress（Docker）
  5) 服务器体检/测速
  0) 退出

非交互用法见 README，例如:
  sudo ./scripts/deploy-wordpress.sh --domain example.com -y
EOF
}

case "${1:-}" in
  -h|--help) usage; exit 0 ;;
  "") ;;
  *) echo "未知参数: $1" >&2; usage; exit 1 ;;
esac

ask() {
  # ask "提示" -> echoes answer
  local reply
  printf '%s' "$1" >&2
  read -r reply || reply=""
  printf '%s' "$reply"
}

echo "cloud-deploy-tool — 轻量服务器一键部署"
echo "  1) 安装 Docker + Compose"
echo "  2) 创建 nginx 静态站"
echo "  3) 发布静态站（目录/压缩包/git）"
echo "  4) 部署 WordPress（Docker）"
echo "  5) 服务器体检/测速"
echo "  0) 退出"
choice="$(ask '请选择 [0-5]: ')"

case "$choice" in
  1)
    "$ROOT_DIR/scripts/install-docker.sh"
    ;;
  2)
    domain="$(ask '域名（如 example.com）: ')"
    "$ROOT_DIR/scripts/deploy-nginx-static.sh" --domain "$domain" --open-firewall
    ;;
  3)
    domain="$(ask '域名（如 example.com）: ')"
    source="$(ask '本地目录/压缩包路径，或 git 仓库 URL: ')"
    case "$source" in
      http://*|https://*|git@*)
        "$ROOT_DIR/scripts/deploy-static-site.sh" --domain "$domain" --git "$source"
        ;;
      *)
        "$ROOT_DIR/scripts/deploy-static-site.sh" --domain "$domain" --source "$source"
        ;;
    esac
    ;;
  4)
    domain="$(ask '域名（留空则只监听本机 8080）: ')"
    if [ -n "$domain" ]; then
      "$ROOT_DIR/scripts/deploy-wordpress.sh" --domain "$domain" --open-firewall
    else
      "$ROOT_DIR/scripts/deploy-wordpress.sh"
    fi
    ;;
  5)
    "$ROOT_DIR/scripts/server-bench.sh" --network
    ;;
  0|"")
    echo "已退出。"
    ;;
  *)
    echo "无效选择: $choice" >&2
    exit 1
    ;;
esac
