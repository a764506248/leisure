#!/bin/sh
# 部署 leisure/kettle 静态站点到生产机的现有 nginx 容器。
# 只往容器 html 目录下的 kettle/ 子目录写，不改动任何现有文件。
# 用法: deploy-kettle.sh <action> [revision]
#   action: check（只验证，不改动线上）| deploy
set -eu

ACTION="${1:-check}"
REVISION="${2:-unknown}"

DEPLOY_HOST="${DEPLOY_HOST:-118.89.134.100}"
DEPLOY_PORT="${DEPLOY_PORT:-22}"
DEPLOY_USER="${DEPLOY_USER:-root}"
REMOTE_DIR="/opt/leisure/kettle"
CONTAINER="job-search-assistant-web-1"
PUBLIC_URL="${PUBLIC_URL:-https://jsazhushou.cn}"
SRC="kettle"

case "$ACTION" in
  check|deploy) ;;
  *) echo "未知操作: $ACTION" >&2; exit 1 ;;
esac

if [ ! -f "$SRC/index.html" ]; then
  echo "找不到 $SRC/index.html，当前目录: $(pwd)" >&2
  exit 1
fi

SSH_OPTS="-o BatchMode=yes -o StrictHostKeyChecking=yes -o UserKnownHostsFile=$DEPLOY_KNOWN_HOSTS -p $DEPLOY_PORT -i $DEPLOY_KEY"

echo "== 打包 =="
tar czf kettle-release.tgz -C "$SRC" index.html en cn
ls -l kettle-release.tgz

echo "== 上传到 $DEPLOY_HOST =="
scp $SSH_OPTS kettle-release.tgz "$DEPLOY_USER@$DEPLOY_HOST:/tmp/kettle-release.tgz"

if [ "$ACTION" = "check" ]; then
  echo "== check：只验证连通性，不改动线上 =="
  ssh $SSH_OPTS "$DEPLOY_USER@$DEPLOY_HOST" "set -eu
    test -d '$REMOTE_DIR'
    docker inspect '$CONTAINER' >/dev/null
    docker exec '$CONTAINER' sh -c 'grep -q "location /kettle" /etc/nginx/conf.d/default.conf'
    echo 'check ok: 目标机可达，容器存在，nginx 已配置 /kettle，未做任何改动'
  "
  exit 0
fi

echo "== 部署 =="
ssh $SSH_OPTS "$DEPLOY_USER@$DEPLOY_HOST" "set -eu
  CONTAINER='$CONTAINER'
  REV='$REVISION'

  docker inspect \"\$CONTAINER\" >/dev/null

  rm -rf /tmp/kettle-stage
  mkdir -p /tmp/kettle-stage
  tar xzf /tmp/kettle-release.tgz -C /tmp/kettle-stage
  find /tmp/kettle-stage -name '._*' -delete

  for f in index.html en/index.html cn/index.html; do
    test -s \"/tmp/kettle-stage/\$f\" || { echo \"缺少 \$f\" >&2; exit 1; }
  done

  # 备份线上版本，便于回滚
  if docker exec \"\$CONTAINER\" test -d /usr/share/nginx/html/kettle; then
    docker exec \"\$CONTAINER\" sh -c 'rm -rf /tmp/kettle-prev && cp -a /usr/share/nginx/html/kettle /tmp/kettle-prev'
    echo '已备份线上版本到容器内 /tmp/kettle-prev'
  fi

  docker exec \"\$CONTAINER\" sh -c 'rm -rf /usr/share/nginx/html/kettle.new'
  docker cp /tmp/kettle-stage/. \"\$CONTAINER\":/usr/share/nginx/html/kettle.new
  docker exec \"\$CONTAINER\" sh -c '
    set -eu
    cd /usr/share/nginx/html
    [ -d kettle ] && mv kettle kettle.old || true
    mv kettle.new kettle
    rm -rf kettle.old
  '

  if ! docker exec \"\$CONTAINER\" sh -c 'grep -q "location /kettle" /etc/nginx/conf.d/default.conf'; then
    echo 'nginx 配置里没有 location /kettle，站点无法访问' >&2
    exit 1
  fi

  docker exec \"\$CONTAINER\" nginx -t
  docker exec \"\$CONTAINER\" nginx -s reload

  rm -rf /tmp/kettle-stage /tmp/kettle-release.tgz
  echo \"部署完成: \$REV\"
"

echo "== 健康检查（在部署机上执行，那里有 curl）=="
ssh $SSH_OPTS "$DEPLOY_USER@$DEPLOY_HOST" "set -eu
  URL='$PUBLIC_URL'
  sleep 3
  fail=0
  for p in /kettle/ /kettle/en/ /kettle/cn/; do
    code=\$(curl -sS -m 20 -o /dev/null -w '%{http_code}' \"\$URL\$p\" || echo 000)
    echo \"\$URL\$p -> \$code\"
    [ \"\$code\" = 200 ] || fail=1
  done
  echo '== 现有站点回归 =='
  for p in / /healthz; do
    code=\$(curl -sS -m 20 -o /dev/null -w '%{http_code}' \"\$URL\$p\" || echo 000)
    echo \"\$URL\$p -> \$code\"
    [ \"\$code\" = 200 ] || fail=1
  done
  if [ \"\$fail\" != 0 ]; then echo '健康检查未全部通过' >&2; exit 1; fi
"
echo "== 完成 =="
