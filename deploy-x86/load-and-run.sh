#!/usr/bin/env bash
# 在 x86 设备上执行（已从网站下载 bililive-tools-amd64.tar.gz）：
#   bash load-and-run.sh /path/to/bililive-tools-amd64.tar.gz
set -euo pipefail

ARCHIVE="${1:-bililive-tools-amd64.tar.gz}"
IMAGE="${IMAGE:-bililive-tools:local}"
DEPLOY_DIR="${DEPLOY_DIR:-/opt/biliLive-tools}"

if [ ! -f "$ARCHIVE" ]; then
  echo "ERROR: 找不到镜像包 $ARCHIVE" >&2
  exit 1
fi

if [ -f "$ARCHIVE.sha256" ]; then
  echo "==> 校验 sha256 ..."
  (cd "$(dirname "$ARCHIVE")" && sha256sum -c "$(basename "$ARCHIVE.sha256")")
fi

echo "==> 加载镜像 $ARCHIVE ..."
docker load -i "$ARCHIVE"

arch="$(docker image inspect "$IMAGE" --format '{{.Architecture}}/{{.Os}}')"
echo "==> 镜像平台: $arch"
if [ "$arch" != "amd64/linux" ]; then
  echo "ERROR: 镜像架构不是 linux/amd64，无法在 x86 设备运行" >&2
  exit 1
fi

mkdir -p "$DEPLOY_DIR/data" "$DEPLOY_DIR/video" "$DEPLOY_DIR/fonts"
if [ -f "$(dirname "$0")/docker-compose.yml" ] && [ ! -f "$DEPLOY_DIR/docker-compose.yml" ]; then
  cp "$(dirname "$0")/docker-compose.yml" "$DEPLOY_DIR/docker-compose.yml"
fi

echo "==> 部署目录: $DEPLOY_DIR"
echo "启动前请确认 $DEPLOY_DIR/docker-compose.yml 中已替换 BILILIVE_TOOLS_PASSKEY 与 BILILIVE_TOOLS_BILIKEY，"
echo "并按 ./data ./video 的属主调整 PUID/PGID；然后执行："
echo "  cd $DEPLOY_DIR && docker compose up -d && docker compose logs -f"
