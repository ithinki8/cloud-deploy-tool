#!/usr/bin/env bash
# Shared helpers for cloud-deploy-tool. Source this file; do not run it directly.

log()  { printf '[INFO] %s\n' "$*"; }
warn() { printf '[WARN] %s\n' "$*" >&2; }
die()  { printf '[ERROR] %s\n' "$*" >&2; exit 1; }

command_exists() { command -v "$1" >/dev/null 2>&1; }

require_root() {
  if [ "${EUID:-$(id -u)}" -ne 0 ]; then
    die "请用 root 运行，或在命令前加 sudo。"
  fi
}

# Populates OS_ID, OS_VERSION_ID, OS_CODENAME, OS_PRETTY from /etc/os-release.
detect_os() {
  OS_ID="unknown"; OS_VERSION_ID=""; OS_CODENAME=""; OS_PRETTY="unknown"
  if [ -r /etc/os-release ]; then
    # shellcheck disable=SC1091
    . /etc/os-release
    OS_ID="${ID:-unknown}"
    OS_VERSION_ID="${VERSION_ID:-}"
    OS_CODENAME="${VERSION_CODENAME:-${UBUNTU_CODENAME:-}}"
    OS_PRETTY="${PRETTY_NAME:-$OS_ID}"
  fi
  export OS_ID OS_VERSION_ID OS_CODENAME OS_PRETTY
}

is_debian_like() {
  detect_os
  case "$OS_ID" in
    ubuntu|debian) return 0 ;;
    *) return 1 ;;
  esac
}

is_rhel_like() {
  detect_os
  case "$OS_ID" in
    centos|rhel|rocky|almalinux|fedora|alinux|anolis|tencentos|opencloudos) return 0 ;;
    *) return 1 ;;
  esac
}

pkg_install() {
  # pkg_install pkg1 pkg2 ...
  if is_debian_like; then
    export DEBIAN_FRONTEND=noninteractive
    apt-get update -y
    apt-get install -y "$@"
  elif is_rhel_like; then
    if command_exists dnf; then
      dnf install -y "$@"
    else
      yum install -y "$@"
    fi
  else
    detect_os
    die "暂不支持的系统：$OS_PRETTY（目前支持 Ubuntu/Debian 与 CentOS/RHEL 系，含阿里云 Linux、腾讯云 TencentOS）。"
  fi
}

confirm() {
  # confirm "prompt" ; honours ASSUME_YES=1
  if [ "${ASSUME_YES:-0}" = "1" ]; then
    return 0
  fi
  local reply
  printf '%s [y/N] ' "$1"
  read -r reply || reply=""
  case "$reply" in
    y|Y|yes|YES) return 0 ;;
    *) die "已取消。" ;;
  esac
}

service_enable_now() {
  # service_enable_now nginx
  if command_exists systemctl && [ -d /run/systemd/system ]; then
    systemctl enable --now "$1" || systemctl restart "$1"
  elif command_exists service; then
    service "$1" restart || service "$1" start
  else
    warn "未检测到 systemd/service，请手动启动 $1。"
  fi
}

service_reload() {
  if command_exists systemctl && [ -d /run/systemd/system ]; then
    systemctl reload "$1" || systemctl restart "$1"
  elif command_exists service; then
    service "$1" reload || service "$1" restart
  else
    warn "未检测到 systemd/service，请手动重载 $1。"
  fi
}

valid_domain() {
  # Loose hostname check: labels of letters/digits/hyphens separated by dots.
  case "$1" in
    ""|.*|*.|*..*|*[!A-Za-z0-9.-]*) return 1 ;;
    *) return 0 ;;
  esac
}

public_ip() {
  local ip=""
  if command_exists curl; then
    ip="$(curl -fsS --max-time 3 https://api.ipify.org 2>/dev/null || true)"
  fi
  if [ -z "$ip" ]; then
    ip="$(hostname -I 2>/dev/null | awk '{print $1}')"
  fi
  printf '%s' "${ip:-未知}"
}

# --- nginx helpers -----------------------------------------------------------

nginx_install() {
  if ! command_exists nginx; then
    log "安装 nginx ..."
    pkg_install nginx
  fi
}

# Where to drop a server block, depending on distro layout.
nginx_site_path() {
  # nginx_site_path <name>
  if [ -d /etc/nginx/sites-available ]; then
    printf '/etc/nginx/sites-available/%s' "$1"
  else
    printf '/etc/nginx/conf.d/%s.conf' "$1"
  fi
}

nginx_enable_site() {
  # nginx_enable_site <name>
  if [ -d /etc/nginx/sites-available ] && [ -d /etc/nginx/sites-enabled ]; then
    ln -sf "/etc/nginx/sites-available/$1" "/etc/nginx/sites-enabled/$1"
  fi
}

nginx_test_and_reload() {
  nginx -t
  service_enable_now nginx
  service_reload nginx
}

web_user() {
  if id www-data >/dev/null 2>&1; then
    printf 'www-data'
  elif id nginx >/dev/null 2>&1; then
    printf 'nginx'
  else
    printf 'root'
  fi
}

open_firewall_http() {
  # Only called when the user passes --open-firewall.
  if command_exists ufw && ufw status 2>/dev/null | grep -qi '^Status: active'; then
    log "ufw 放行 80/443 ..."
    ufw allow 80/tcp || true
    ufw allow 443/tcp || true
  elif command_exists firewall-cmd && firewall-cmd --state >/dev/null 2>&1; then
    log "firewalld 放行 http/https ..."
    firewall-cmd --permanent --add-service=http || true
    firewall-cmd --permanent --add-service=https || true
    firewall-cmd --reload || true
  else
    warn "未检测到启用中的 ufw/firewalld；别忘了在云控制台安全组放行 80/443。"
  fi
}
