#!/usr/bin/env bash
set -Eeuo pipefail
cd -- "$(dirname -- "$0")/.."
docker compose config --quiet
docker compose up --build -d --wait --wait-timeout 180
for service in orders-api notify-svc; do
  uid=$(docker compose exec -T "$service" id -u)
  [[ "$uid" != 0 ]] || { echo "$service is root" >&2; exit 1; }
done
docker compose exec -T mysql sh -c 'MYSQL_PWD="$MYSQL_PASSWORD" mysql -u "$MYSQL_USER" "$MYSQL_DATABASE" -e "SELECT reference,item,quantity FROM orders_order"'
curl -fsS "http://127.0.0.1:${ORDERS_PORT:-8000}/health" | jq -e '.status == "ok"'
curl -fsS "http://127.0.0.1:${ORDERS_PORT:-8000}/orders" | jq -e '.orders | length >= 3'
curl -fsS "http://127.0.0.1:${NOTIFY_PORT:-3000}/health" | jq -e '.status == "ok"'
curl -fsS "http://127.0.0.1:${NOTIFY_PORT:-3000}/notify" | jq -e '.status == "ok"'
docker compose logs --no-color notify-svc | grep -q 'health request'
echo "Local MySQL, endpoints, non-root users and notification logs verified"
