#!/usr/bin/env bash
# Publish a static site (local dir / tarball / git repo) into an nginx root,
# with a timestamped backup of the previous version.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC1091
. "$SCRIPT_DIR/../lib/common.sh"

ASSUME_YES="${ASSUME_YES:-0}"
DRY_RUN=0
DOMAIN=""
ROOT_DIR=""
SOURCE=""
GIT_URL=""
GIT_BRANCH=""
KEEP_BACKUPS=3
SKIP_NGINX=0

usage() {
  cat <<'EOF'
用法: sudo ./scripts/deploy-static-site.sh --domain example.com (--source <目录|压缩包> | --git <仓库URL>) [选项]

选项:
  --domain <域名>     站点域名（必填）
  --source <路径>     本地目录或 .tar.gz/.tgz/.zip 压缩包
  --git <URL>         从 git 仓库拉取（与 --source 二选一）
  --branch <分支>     git 分支（默认仓库默认分支）
  --root <目录>       发布目录（默认 /var/www/<域名>）
  --keep-backups <n>  保留最近 n 份备份（默认 3，0=不备份）
  --skip-nginx        只同步文件，不创建/重载 nginx 站点
  -y                  不询问
  --dry-run           只打印计划，不改动文件
  -h, --help          显示帮助

旧版本会备份到 /var/backups/cloud-deploy-tool/<域名>-<时间>.tar.gz。
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --domain) DOMAIN="${2:-}"; shift ;;
    --source) SOURCE="${2:-}"; shift ;;
    --git) GIT_URL="${2:-}"; shift ;;
    --branch) GIT_BRANCH="${2:-}"; shift ;;
    --root) ROOT_DIR="${2:-}"; shift ;;
    --keep-backups) KEEP_BACKUPS="${2:-}"; shift ;;
    --skip-nginx) SKIP_NGINX=1 ;;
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
if [ -n "$SOURCE" ] && [ -n "$GIT_URL" ]; then
  die "--source 与 --git 只能选一个。"
fi
if [ -z "$SOURCE" ] && [ -z "$GIT_URL" ]; then
  die "必须提供 --source 或 --git。"
fi
case "$KEEP_BACKUPS" in (*[!0-9]*|"") die "--keep-backups 必须是数字" ;; esac
[ -n "$ROOT_DIR" ] || ROOT_DIR="/var/www/$DOMAIN"
BACKUP_DIR="/var/backups/cloud-deploy-tool"

if [ "$DRY_RUN" = "1" ]; then
  [ -n "$SOURCE" ] && log "[dry-run] 来源: $SOURCE"
  [ -n "$GIT_URL" ] && log "[dry-run] 来源: git $GIT_URL ${GIT_BRANCH:+(分支 $GIT_BRANCH)}"
  log "[dry-run] 备份 $ROOT_DIR 到 $BACKUP_DIR（保留 $KEEP_BACKUPS 份）"
  log "[dry-run] 同步文件到 $ROOT_DIR 并修正权限"
  [ "$SKIP_NGINX" = "0" ] && log "[dry-run] 创建/重载 nginx 站点 $DOMAIN"
  exit 0
fi

require_root
confirm "将把站点发布到 $ROOT_DIR（域名 $DOMAIN），旧文件会被备份后覆盖，继续？"

command_exists rsync || pkg_install rsync
command_exists tar || pkg_install tar

WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT
SRC_DIR=""

if [ -n "$GIT_URL" ]; then
  command_exists git || pkg_install git
  log "克隆 $GIT_URL ..."
  if [ -n "$GIT_BRANCH" ]; then
    git clone --depth 1 --branch "$GIT_BRANCH" "$GIT_URL" "$WORK_DIR/repo"
  else
    git clone --depth 1 "$GIT_URL" "$WORK_DIR/repo"
  fi
  rm -rf "$WORK_DIR/repo/.git"
  SRC_DIR="$WORK_DIR/repo"
elif [ -d "$SOURCE" ]; then
  SRC_DIR="$SOURCE"
elif [ -f "$SOURCE" ]; then
  mkdir -p "$WORK_DIR/unpack"
  case "$SOURCE" in
    *.tar.gz|*.tgz) tar -xzf "$SOURCE" -C "$WORK_DIR/unpack" ;;
    *.tar)          tar -xf  "$SOURCE" -C "$WORK_DIR/unpack" ;;
    *.zip)
      command_exists unzip || pkg_install unzip
      unzip -q "$SOURCE" -d "$WORK_DIR/unpack"
      ;;
    *) die "不支持的压缩格式: $SOURCE（支持 .tar.gz/.tgz/.tar/.zip）" ;;
  esac
  # If the archive wraps everything in one folder, publish that folder.
  entries="$(find "$WORK_DIR/unpack" -mindepth 1 -maxdepth 1 | wc -l)"
  if [ "$entries" = "1" ] && [ -d "$(find "$WORK_DIR/unpack" -mindepth 1 -maxdepth 1)" ] \
     && [ ! -f "$WORK_DIR/unpack/index.html" ]; then
    SRC_DIR="$(find "$WORK_DIR/unpack" -mindepth 1 -maxdepth 1)"
  else
    SRC_DIR="$WORK_DIR/unpack"
  fi
else
  die "来源不存在: $SOURCE"
fi

if [ ! -f "$SRC_DIR/index.html" ]; then
  warn "来源里没有 index.html，发布后首页可能 404，请确认目录选对了。"
  confirm "仍要继续发布？"
fi

mkdir -p "$ROOT_DIR" "$BACKUP_DIR"

if [ "$KEEP_BACKUPS" -gt 0 ] && [ -n "$(ls -A "$ROOT_DIR" 2>/dev/null)" ]; then
  stamp="$(date +%Y%m%d-%H%M%S)"
  backup_file="$BACKUP_DIR/$DOMAIN-$stamp.tar.gz"
  log "备份旧版本到 $backup_file ..."
  tar -czf "$backup_file" -C "$(dirname "$ROOT_DIR")" "$(basename "$ROOT_DIR")"
  # Prune old backups for this domain, keep the newest $KEEP_BACKUPS.
  ls -1t "$BACKUP_DIR/$DOMAIN"-*.tar.gz 2>/dev/null \
    | tail -n "+$((KEEP_BACKUPS + 1))" \
    | while read -r old; do rm -f "$old"; done || true
fi

log "同步文件到 $ROOT_DIR ..."
rsync -a --delete "$SRC_DIR"/ "$ROOT_DIR"/

WUSER="$(web_user)"
chown -R "$WUSER":"$WUSER" "$ROOT_DIR" 2>/dev/null || true
find "$ROOT_DIR" -type d -exec chmod 755 {} +
find "$ROOT_DIR" -type f -exec chmod 644 {} +

if [ "$SKIP_NGINX" = "0" ]; then
  ASSUME_YES=1 "$SCRIPT_DIR/deploy-nginx-static.sh" \
    --domain "$DOMAIN" --root "$ROOT_DIR" -y
fi

log "发布完成: http://$DOMAIN/"
