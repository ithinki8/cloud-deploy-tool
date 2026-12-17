#!/usr/bin/env bash
# Deploy WordPress + MariaDB with Docker Compose, optionally behind nginx.
# Re-running keeps existing passwords and data (idempotent).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC1091
. "$SCRIPT_DIR/../lib/common.sh"

ASSUME_YES="${ASSUME_YES:-0}"
DRY_RUN=0
DOMAIN=""
APP_DIR="/opt/wordpress"
PORT=8080
EXPOSE=0
OPEN_FIREWALL=0

usage() {
  cat <<'EOF'
用法: sudo ./scripts/deploy-wordpress.sh [选项]

选项:
  --domain <域名>     绑定域名并用 nginx 反向代理（推荐）
  --dir <目录>        部署目录（默认 /opt/wordpress）
  --port <端口>       WordPress 容器映射端口（默认 8080）
  --expose            无域名时把端口直接暴露到公网（默认只监听 127.0.0.1）
  --open-firewall     用 ufw/firewalld 放行 80/443
  -y                  不询问（缺 Docker 时自动安装）
  --dry-run           只打印计划，不改动系统
  -h, --help          显示帮助

数据库密码随机生成并保存在 <部署目录>/.env（权限 600），请妥善备份。
数据在 Docker 卷 wordpress_db / wordpress_files 中，删容器不丢数据。
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --domain) DOMAIN="${2:-}"; shift ;;
    --dir) APP_DIR="${2:-}"; shift ;;
    --port) PORT="${2:-}"; shift ;;
    --expose) EXPOSE=1 ;;
    --open-firewall) OPEN_FIREWALL=1 ;;
    -y) ASSUME_YES=1 ;;
    --dry-run) DRY_RUN=1 ;;
    -h|--help) usage; exit 0 ;;
    *) die "未知参数: $1（用 --help 查看用法）" ;;
  esac
  shift
done
export ASSUME_YES

case "$PORT" in (*[!0-9]*|"") die "端口必须是数字: $PORT" ;; esac
if [ -n "$DOMAIN" ]; then
  valid_domain "$DOMAIN" || die "域名格式不正确: $DOMAIN"
fi

BIND_ADDR="127.0.0.1"
[ "$EXPOSE" = "1" ] && BIND_ADDR="0.0.0.0"
if [ -z "$DOMAIN" ] && [ "$EXPOSE" = "0" ]; then
  warn "未提供 --domain 且未 --expose：WordPress 只监听 127.0.0.1:$PORT，外网打不开。"
fi

if [ "$DRY_RUN" = "1" ]; then
  log "[dry-run] 检查/安装 Docker 与 Compose 插件"
  log "[dry-run] 在 $APP_DIR 生成 docker-compose.yml 与 .env（已有则保留密码）"
  log "[dry-run] 启动 wordpress + mariadb，监听 $BIND_ADDR:$PORT"
  [ -n "$DOMAIN" ] && log "[dry-run] nginx 反向代理 $DOMAIN -> 127.0.0.1:$PORT"
  exit 0
fi

require_root
confirm "将在 $APP_DIR 部署 WordPress${DOMAIN:+（域名 $DOMAIN）}，继续？"

if ! command_exists docker || ! docker compose version >/dev/null 2>&1; then
  log "Docker/Compose 未就绪，先运行安装脚本 ..."
  ASSUME_YES="$ASSUME_YES" "$SCRIPT_DIR/install-docker.sh" -y
fi

mkdir -p "$APP_DIR"
cd "$APP_DIR"

gen_password() {
  if command_exists openssl; then
    openssl rand -base64 24 | tr -d '/+=' | cut -c1-24
  else
    head -c 32 /dev/urandom | od -An -tx1 | tr -d ' \n' | cut -c1-24
  fi
}

if [ -f .env ]; then
  log "检测到已有 .env，保留原数据库密码。"
else
  umask 077
  cat > .env <<EOF
WORDPRESS_DB_NAME=wordpress
WORDPRESS_DB_USER=wordpress
WORDPRESS_DB_PASSWORD=$(gen_password)
MYSQL_ROOT_PASSWORD=$(gen_password)
EOF
  chmod 600 .env
  log "已生成随机数据库密码并保存到 $APP_DIR/.env（权限 600）。"
fi

cat > docker-compose.yml <<EOF
services:
  db:
    image: mariadb:11
    container_name: wordpress-db
    restart: unless-stopped
    environment:
      MARIADB_DATABASE: \${WORDPRESS_DB_NAME}
      MARIADB_USER: \${WORDPRESS_DB_USER}
      MARIADB_PASSWORD: \${WORDPRESS_DB_PASSWORD}
      MARIADB_ROOT_PASSWORD: \${MYSQL_ROOT_PASSWORD}
    volumes:
      - db_data:/var/lib/mysql
    healthcheck:
      test: ["CMD", "healthcheck.sh", "--connect", "--innodb_initialized"]
      interval: 10s
      timeout: 5s
      retries: 10

  wordpress:
    image: wordpress:6-apache
    container_name: wordpress
    restart: unless-stopped
    depends_on:
      db:
        condition: service_healthy
    ports:
      - "$BIND_ADDR:$PORT:80"
    environment:
      WORDPRESS_DB_HOST: db:3306
      WORDPRESS_DB_NAME: \${WORDPRESS_DB_NAME}
      WORDPRESS_DB_USER: \${WORDPRESS_DB_USER}
      WORDPRESS_DB_PASSWORD: \${WORDPRESS_DB_PASSWORD}
    volumes:
      - wp_files:/var/www/html

volumes:
  db_data:
    name: wordpress_db
  wp_files:
    name: wordpress_files
EOF

log "拉取镜像并启动（首次较慢）..."
docker compose up -d

log "等待 WordPress 响应 ..."
ready=0
for _ in $(seq 1 30); do
  if command_exists curl && curl -fsS -o /dev/null --max-time 2 "http://127.0.0.1:$PORT/"; then
    ready=1
    break
  fi
  sleep 2
done
[ "$ready" = "1" ] || warn "60 秒内未等到响应，可用 docker compose -f $APP_DIR/docker-compose.yml logs 查看日志。"

if [ -n "$DOMAIN" ]; then
  nginx_install
  SITE_NAME="$(printf '%s' "$DOMAIN" | tr '.' '-')"
  SITE_PATH="$(nginx_site_path "$SITE_NAME")"
  cat > "$SITE_PATH" <<EOF
server {
    listen 80;
    listen [::]:80;
    server_name $DOMAIN;

    client_max_body_size 64m;

    location / {
        proxy_pass http://127.0.0.1:$PORT;
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
    }

    access_log /var/log/nginx/$SITE_NAME.access.log;
    error_log  /var/log/nginx/$SITE_NAME.error.log;
}
EOF
  nginx_enable_site "$SITE_NAME"
  [ "$OPEN_FIREWALL" = "1" ] && open_firewall_http
  nginx_test_and_reload
  log "完成: 打开 http://$DOMAIN/ 按向导创建管理员账号。"
else
  if [ "$EXPOSE" = "1" ]; then
    log "完成: 打开 http://$(public_ip):$PORT/ 按向导创建管理员账号（记得安全组放行 $PORT）。"
  else
    log "完成: WordPress 在 127.0.0.1:$PORT，可用 SSH 隧道访问，或重跑并加 --domain。"
  fi
fi

log "常用命令: cd $APP_DIR && docker compose ps / logs -f / down（down 不删数据卷）"
