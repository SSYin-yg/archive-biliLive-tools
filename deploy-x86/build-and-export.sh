#!/usr/bin/env bash
# 在已安装 Docker 的构建机上、于 biliLive-tools 仓库根目录执行：
#   bash build-and-export.sh
# 产物：./bililive-tools-amd64.tar.gz 与 ./bililive-tools-amd64.tar.gz.sha256
# 用途：本地测试 + 导出离线镜像包供上传，目标设备只需 docker load
set -euo pipefail

# Windows Git Bash 下 docker.exe 常不在 PATH，自动补全常见安装路径
if ! command -v docker >/dev/null 2>&1; then
  for d in "/c/Program Files/Docker/Docker/resources/bin" "$LOCALAPPDATA/Docker/bin"; do
    if [ -f "$d/docker.exe" ] || [ -f "$d/docker" ]; then
      export PATH="$d:$PATH"
      break
    fi
  done
fi

# Windows Git Bash 会把 /api、/app/video 等 POSIX 路径自动改写成 Windows 路径，
# 导致前端 VITE_DEFAULT_SERVER 与容器内 BILILIVE_TOOLS_DELETE_DIRS 被污染；
# 在调用 docker.exe 前禁用该转换
case "$(uname -s)" in
  MINGW*|MSYS*|CYGWIN*) export MSYS_NO_PATHCONV=1 ;;
esac

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
IMAGE="${IMAGE:-bililive-tools:local}"
OUT="${OUT:-$(pwd)/bililive-tools-amd64.tar.gz}"
DOCKERFILE="${DOCKERFILE:-$SCRIPT_DIR/Dockerfile.local}"
TEST_NAME="bililive-tools-test"

if [ ! -f docker/Dockerfile ] || [ ! -f package.json ]; then
  echo "ERROR: 请在仓库根目录执行本脚本（需存在 docker/Dockerfile 与 package.json）" >&2
  exit 1
fi
if [ ! -f "$DOCKERFILE" ]; then
  echo "ERROR: 找不到构建用 Dockerfile: $DOCKERFILE" >&2
  exit 1
fi

if ! docker info >/dev/null 2>&1; then
  echo "ERROR: Docker 守护进程不可用，请先启动 Docker Desktop / Docker Engine" >&2
  exit 1
fi

echo "==> 检查基础镜像 node:24.18 ..."
docker pull node:24.18

echo "==> 构建前网络自检（失败仅提示，不中断）..."
for u in \
  "https://registry.npmjs.org/" \
  "https://github.com/renmu123/biliLive-tools/releases" \
  "https://huggingface.co/mydubber-org/yamnet-onnx/resolve/fc1697c/yamnet.onnx" \
  "https://dl.cloudsmith.io/public/caddy/stable/debian.deb.txt"; do
  if curl -I -L --max-time 10 -s -o /dev/null "$u"; then
    echo "  OK   $u"
  else
    echo "  WARN 无法访问: $u （若构建在此步失败，需配置代理或改离线源）"
  fi
done

if command -v cygpath >/dev/null 2>&1; then
  DOCKERFILE_BUILD="$(cygpath -w "$DOCKERFILE")"
else
  DOCKERFILE_BUILD="$DOCKERFILE"
fi

args=(
  build
  --platform linux/amd64
  -f "$DOCKERFILE_BUILD"
  --target fullstack
  --build-arg VITE_DEFAULT_SERVER=/api
  --build-arg VITE_FULLSTACK=true
  --progress=plain
  -t "$IMAGE"
  .
)
# 宿主机代理若为 127.0.0.1/localhost，容器内部不可达，需改写为 host.docker.internal
dockerize_proxy() {
  printf '%s' "$1" | sed -E 's#(https?://)(127\.0\.0\.1|localhost)(:[0-9]+)?#\1host.docker.internal\3#g'
}
HTTP_PROXY_BUILD="$(dockerize_proxy "${HTTP_PROXY:-}")"
HTTPS_PROXY_BUILD="$(dockerize_proxy "${HTTPS_PROXY:-}")"
if [ -n "$HTTP_PROXY_BUILD" ]; then
  args+=(--build-arg "HTTP_PROXY=$HTTP_PROXY_BUILD")
fi
if [ -n "$HTTPS_PROXY_BUILD" ]; then
  args+=(--build-arg "HTTPS_PROXY=$HTTPS_PROXY_BUILD")
fi
if [ -n "${NO_PROXY:-}" ]; then
  args+=(--build-arg "NO_PROXY=$NO_PROXY")
fi

echo "==> 开始构建全栈镜像 $IMAGE (linux/amd64) ..."
docker "${args[@]}"

echo "==> 本地启动测试容器 $TEST_NAME ..."
TEST_DIR="$(pwd)/.docker-test"
mkdir -p "$TEST_DIR/data" "$TEST_DIR/video" "$TEST_DIR/fonts"
docker rm -f "$TEST_NAME" >/dev/null 2>&1 || true
docker run -d --name "$TEST_NAME" --platform linux/amd64 -p 3000:3000 \
  -v "$TEST_DIR/data:/app/data" \
  -v "$TEST_DIR/video:/app/video" \
  -v "$TEST_DIR/fonts:/usr/share/fonts" \
  -e BILILIVE_TOOLS_PASSKEY=localtest \
  -e BILILIVE_TOOLS_BILIKEY=localtestkey \
  -e BILILIVE_TOOLS_DELETE_DIRS=/app/video \
  -e TZ=Asia/Shanghai \
  "$IMAGE"

echo "==> 等待 HTTP 3000 就绪（最多 60 秒）..."
ok=0
for _ in $(seq 1 60); do
  if curl -fsS --max-time 2 http://127.0.0.1:3000/ >/dev/null 2>&1; then
    ok=1
    break
  fi
  sleep 1
done
if [ "$ok" -ne 1 ]; then
  echo "ERROR: 本地测试容器未就绪，日志如下：" >&2
  docker logs --tail 80 "$TEST_NAME" >&2 || true
  exit 1
fi
echo "OK: http://127.0.0.1:3000 可访问（登录密钥 localtest）"
docker logs --tail 30 "$TEST_NAME"
echo "手动测试完成后可执行：docker rm -f $TEST_NAME"

echo "==> 导出离线镜像包 $OUT ..."
docker save "$IMAGE" | gzip -c > "$OUT"
if command -v sha256sum >/dev/null 2>&1; then
  sha256sum "$OUT" > "$OUT.sha256"
else
  shasum -a 256 "$OUT" > "$OUT.sha256"
fi
ls -lh "$OUT" "$OUT.sha256"
echo "==> 完成。将以上两个文件上传到网站，目标 x86 设备使用 load-and-run.sh 加载。"
