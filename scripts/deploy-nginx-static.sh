#!/usr/bin/env bash
# Create an nginx static-site vhost. Idempotent; safe to re-run.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC1091
. "$SCRIPT_DIR/../lib/common.sh"

ASSUME_YES="${ASSUME_YES:-0}"
DRY_RUN=0
DOMAIN=""
ROOT_DIR=""
PORT=80
OPEN_FIREWALL=0

usage() {
  cat <<'EOF'
用法: sudo ./scripts/deploy-nginx-static.sh --domain example.com [选项]

选项:
  --domain <域名>     站点域名（必填；只用 IP 访问可填服务器 IP）
  --root <目录>       网站根目录（默认 /var/www/<域名>）
  --port <端口>       监听端口（默认 80）
  --open-firewall     同时用 ufw/firewalld 放行 80/443
  -y                  不询问
  --dry-run           只打印计划，不改动系统
  -h, --help          显示帮助

注意: 云服务器还要在控制台安全组放行对应端口；域名需先解析到本机。
HTTPS 可在解析生效后用 certbot 申请，见 README。
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --domain) DOMAIN="${2:-}"; shift ;;
    --root) ROOT_DIR="${2:-}"; shift ;;
    --port) PORT="${2:-}"; shift ;;
    --open-firewall) OPEN_FIREWALL=1 ;;
    -y) ASSUME_YES=1 ;;
    --dry-run) DRY_RUN=1 ;;
    -h|--help) usage; exit 0 ;;
    *) die "未知参数: $1（用 --help 查看用法）" ;;
  esac
  shift
done
export ASSUME_YES

[ -n "$DOMAIN" ] || { usage; die "缺少 --domain"; }
valid_domain "$DOMAIN" || die "域名格式不正确: $DOMAIN"
case "$PORT" in (*[!0-9]*|"") die "端口必须是数字: $PORT" ;; esac
[ -n "$ROOT_DIR" ] || ROOT_DIR="/var/www/$DOMAIN"

SITE_NAME="$(printf '%s' "$DOMAIN" | tr '.' '-')"
SITE_PATH="$(nginx_site_path "$SITE_NAME")"

if [ "$DRY_RUN" = "1" ]; then
  log "[dry-run] 安装 nginx（如未装）"
  log "[dry-run] 创建根目录 $ROOT_DIR（无 index.html 时生成占位页）"
  log "[dry-run] 写入站点配置 $SITE_PATH（$DOMAIN:$PORT -> $ROOT_DIR）"
  log "[dry-run] nginx -t 后重载"
  exit 0
fi

require_root
confirm "将为 $DOMAIN 创建 nginx 静态站（根目录 $ROOT_DIR），继续？"

nginx_install
mkdir -p "$ROOT_DIR"

if [ ! -f "$ROOT_DIR/index.html" ]; then
  cat > "$ROOT_DIR/index.html" <<EOF
<!DOCTYPE html>
<html lang="zh-CN">
<head><meta charset="utf-8"><title>$DOMAIN</title></head>
<body style="font-family:sans-serif;text-align:center;margin-top:15vh">
<h1>$DOMAIN 已上线</h1>
<p>这是 cloud-deploy-tool 生成的占位页，把你的静态文件放到 $ROOT_DIR 即可替换。</p>
</body>
</html>
EOF
  log "已生成占位页 $ROOT_DIR/index.html"
fi

WUSER="$(web_user)"
chown -R "$WUSER":"$WUSER" "$ROOT_DIR" 2>/dev/null || true
chmod 755 "$ROOT_DIR"

cat > "$SITE_PATH" <<EOF
server {
    listen $PORT;
    listen [::]:$PORT;
    server_name $DOMAIN;

    root $ROOT_DIR;
    index index.html index.htm;

    location / {
        try_files \$uri \$uri/ =404;
    }

    # 静态资源缓存
    location ~* \.(css|js|png|jpg|jpeg|gif|svg|ico|woff2?)\$ {
        expires 7d;
        access_log off;
    }

    access_log /var/log/nginx/$SITE_NAME.access.log;
    error_log  /var/log/nginx/$SITE_NAME.error.log;
}
EOF
nginx_enable_site "$SITE_NAME"

[ "$OPEN_FIREWALL" = "1" ] && open_firewall_http

nginx_test_and_reload
log "完成: http://$DOMAIN:$PORT/ （根目录 $ROOT_DIR）"
log "若打不开，先查：域名解析、安全组 $PORT 端口、nginx 状态（systemctl status nginx）。"
