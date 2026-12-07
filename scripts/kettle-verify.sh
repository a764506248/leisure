#!/bin/sh
# 部署机本地执行：验证站点文件、容器、nginx 配置是否就绪。不做任何改动。
set -eu

KETTLE_DIR="/opt/leisure/kettle"
CONTAINER="job-search-assistant-web-1"

echo "== 站点文件 =="
for f in index.html en/index.html cn/index.html; do
  if [ ! -s "$KETTLE_DIR/$f" ]; then
    echo "缺少 $KETTLE_DIR/$f" >&2
    exit 1
  fi
  echo "ok  $KETTLE_DIR/$f"
done

echo "== 容器 =="
docker inspect "$CONTAINER" >/dev/null
echo "ok  $CONTAINER 在运行"

echo "== nginx 配置 =="
docker exec "$CONTAINER" sh -c 'grep -q "location /kettle" /etc/nginx/conf.d/default.conf'
echo "ok  nginx 已配置 /kettle"

echo "== 配置语法 =="
docker exec "$CONTAINER" nginx -t

echo "验证通过"
