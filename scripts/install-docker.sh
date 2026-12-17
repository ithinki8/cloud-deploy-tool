#!/usr/bin/env bash
# Install Docker Engine + Compose plugin on Ubuntu/Debian or CentOS/RHEL-like
# cloud servers (Aliyun / Tencent Cloud lightweight & ECS/CVM).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC1091
. "$SCRIPT_DIR/../lib/common.sh"

ASSUME_YES="${ASSUME_YES:-0}"
DRY_RUN=0
ADD_USER=""
VERIFY=0

usage() {
  cat <<'EOF'
用法: sudo ./scripts/install-docker.sh [选项]

选项:
  -y              不询问，直接安装
  --user <用户名> 安装后把该用户加入 docker 组（重新登录后生效）
  --verify        安装后运行 hello-world 验证（会拉取镜像）
  --dry-run       只打印将要执行的步骤，不真正安装
  -h, --help      显示帮助

说明: 已安装 Docker 时只做版本检查与服务启动，可重复运行。
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    -y) ASSUME_YES=1 ;;
    --user) ADD_USER="${2:-}"; shift ;;
    --verify) VERIFY=1 ;;
    --dry-run) DRY_RUN=1 ;;
    -h|--help) usage; exit 0 ;;
    *) die "未知参数: $1（用 --help 查看用法）" ;;
  esac
  shift
done
export ASSUME_YES

detect_os
log "系统: $OS_PRETTY"

if [ "$DRY_RUN" = "1" ]; then
  log "[dry-run] 将通过官方软件源安装 docker-ce、docker-ce-cli、containerd.io、docker-buildx-plugin、docker-compose-plugin"
  [ -n "$ADD_USER" ] && log "[dry-run] 将把用户 $ADD_USER 加入 docker 组"
  [ "$VERIFY" = "1" ] && log "[dry-run] 将运行 hello-world 验证"
  exit 0
fi

require_root

if command_exists docker; then
  log "Docker 已安装: $(docker --version)"
else
  confirm "将在本机安装 Docker Engine，继续？"
  if is_debian_like; then
    export DEBIAN_FRONTEND=noninteractive
    apt-get update -y
    apt-get install -y ca-certificates curl gnupg
    install -m 0755 -d /etc/apt/keyrings
    curl -fsSL "https://download.docker.com/linux/$OS_ID/gpg" \
      | gpg --dearmor --yes -o /etc/apt/keyrings/docker.gpg
    chmod a+r /etc/apt/keyrings/docker.gpg
    arch="$(dpkg --print-architecture)"
    codename="$OS_CODENAME"
    [ -n "$codename" ] || die "无法识别发行版代号，请手动安装 Docker。"
    printf 'deb [arch=%s signed-by=/etc/apt/keyrings/docker.gpg] https://download.docker.com/linux/%s %s stable\n' \
      "$arch" "$OS_ID" "$codename" > /etc/apt/sources.list.d/docker.list
    apt-get update -y
    apt-get install -y docker-ce docker-ce-cli containerd.io \
      docker-buildx-plugin docker-compose-plugin
  elif is_rhel_like; then
    # Docker's CentOS repo works for most RHEL derivatives; fall back to the
    # distro package (common on Alibaba Cloud Linux / TencentOS).
    if command_exists dnf; then
      dnf install -y dnf-plugins-core || true
      dnf config-manager --add-repo https://download.docker.com/linux/centos/docker-ce.repo || true
      if ! dnf install -y docker-ce docker-ce-cli containerd.io \
             docker-buildx-plugin docker-compose-plugin; then
        warn "官方源安装失败，改装发行版自带 docker 包。"
        dnf install -y docker docker-compose-plugin || dnf install -y docker
      fi
    else
      yum install -y yum-utils || true
      yum-config-manager --add-repo https://download.docker.com/linux/centos/docker-ce.repo || true
      if ! yum install -y docker-ce docker-ce-cli containerd.io \
             docker-buildx-plugin docker-compose-plugin; then
        warn "官方源安装失败，改装发行版自带 docker 包。"
        yum install -y docker
      fi
    fi
  else
    die "暂不支持的系统：$OS_PRETTY"
  fi
fi

service_enable_now docker

if [ -n "$ADD_USER" ]; then
  if id "$ADD_USER" >/dev/null 2>&1; then
    usermod -aG docker "$ADD_USER"
    log "用户 $ADD_USER 已加入 docker 组，重新登录后可免 sudo 使用 docker。"
  else
    warn "用户 $ADD_USER 不存在，跳过加组。"
  fi
fi

log "Docker: $(docker --version)"
if docker compose version >/dev/null 2>&1; then
  log "Compose: $(docker compose version)"
else
  warn "未检测到 docker compose 插件，WordPress 脚本将无法运行，请补装 docker-compose-plugin。"
fi

if [ "$VERIFY" = "1" ]; then
  log "运行 hello-world 验证 ..."
  docker run --rm hello-world
fi

log "完成。下一步可用 scripts/deploy-wordpress.sh 部署 WordPress。"
