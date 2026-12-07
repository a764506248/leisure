#!/bin/sh
# 部署机本地执行：把 /opt/leisure/kettle/ 发布到现有 nginx 容器的 html/kettle/。
# 只写 kettle/ 子目录，不改动容器内任何其他文件。
# 用法: kettle-deploy.sh <check|deploy>
set -eu

ACTION="${1:-check}"
KETTLE_DIR="/opt/leisure/kettle"
CONTAINER="job-search-assistant-web-1"
PUBLIC_URL="https://jsazhushou.cn"
STAGE="/tmp/kettle-stage"

case "$ACTION" in
  check|deploy) ;;
  *) echo "未知操作: $ACTION" >&2; exit 1 ;;
esac

echo "== 校验 =="
sh /opt/leisure/kettle-verify.sh

if [ "$ACTION" = "check" ]; then
  echo "== check 完成：未改动线上 =="
  exit 0
fi

echo "== 准备暂存目录 =="
rm -rf "$STAGE"
mkdir -p "$STAGE"
cp -a "$KETTLE_DIR/index.html" "$STAGE/"
cp -a "$KETTLE_DIR/en" "$STAGE/en"
cp -a "$KETTLE_DIR/cn" "$STAGE/cn"
# OG 分享图：缺失时 og:image 会 404
if [ -f "$KETTLE_DIR/kettle-og.png" ]; then
  cp -a "$KETTLE_DIR/kettle-og.png" "$STAGE/"
fi
find "$STAGE" -name '._*' -delete

for f in index.html en/index.html cn/index.html; do
  test -s "$STAGE/$f" || { echo "暂存缺少 $f" >&2; exit 1; }
done
if [ ! -s "$STAGE/kettle-og.png" ]; then
  echo "警告: 缺少 kettle-og.png，社交分享将没有预览图" >&2
fi
echo "暂存就绪"

echo "== 备份线上版本 =="
if docker exec "$CONTAINER" test -d /usr/share/nginx/html/kettle; then
  docker exec "$CONTAINER" sh -c 'rm -rf /tmp/kettle-prev && cp -a /usr/share/nginx/html/kettle /tmp/kettle-prev'
  echo "已备份到容器内 /tmp/kettle-prev"
else
  echo "线上尚无 kettle 目录，无需备份"
fi

echo "== 写入容器 =="
docker exec "$CONTAINER" sh -c 'rm -rf /usr/share/nginx/html/kettle.new'
docker cp "$STAGE/." "$CONTAINER":/usr/share/nginx/html/kettle.new
docker exec "$CONTAINER" sh -c '
  set -eu
  cd /usr/share/nginx/html
  if [ -d kettle ]; then mv kettle kettle.old; fi
  mv kettle.new kettle
  rm -rf kettle.old
'
echo "写入完成"

echo "== 热加载 nginx =="
docker exec "$CONTAINER" nginx -t
docker exec "$CONTAINER" nginx -s reload

rm -rf "$STAGE"

echo "== 健康检查 =="
sleep 3
fail=0
for p in /kettle/ /kettle/en/ /kettle/cn/; do
  code=$(curl -sS -m 20 -o /dev/null -w '%{http_code}' "$PUBLIC_URL$p" || echo 000)
  echo "$PUBLIC_URL$p -> $code"
  [ "$code" = "200" ] || fail=1
done

echo "== 现有站点回归 =="
for p in / /healthz; do
  code=$(curl -sS -m 20 -o /dev/null -w '%{http_code}' "$PUBLIC_URL$p" || echo 000)
  echo "$PUBLIC_URL$p -> $code"
  [ "$code" = "200" ] || fail=1
done

if [ "$fail" != "0" ]; then
  echo "健康检查未全部通过" >&2
  exit 1
fi

echo "== 部署完成 =="
