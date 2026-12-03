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
docker compose exec -T orders-api python - <<'PY'
import os
import subprocess
import sys
import django
os.environ.setdefault("DJANGO_SETTINGS_MODULE", "config.settings")
django.setup()
from django.db import connection
with connection.cursor() as cursor:
    cursor.execute("SELECT GET_LOCK(%s, 0)", ["ea-food-schema-migration"])
    assert cursor.fetchone()[0] == 1
    try:
        result = subprocess.run([sys.executable, "manage.py", "migrate_release"],
                                capture_output=True, text=True)
        assert result.returncode != 0 and "Another database migration" in result.stderr
    finally:
        cursor.execute("SELECT RELEASE_LOCK(%s)", ["ea-food-schema-migration"])
subprocess.run([sys.executable, "manage.py", "migrate_release", "--seed"], check=True)
print("Real MySQL lock rejects overlap and permits retry after release")
PY
# Compose resolves .env itself; use its published ports without sourcing .env as shell code.
orders_address=$(docker compose port orders-api 8000)
notify_address=$(docker compose port notify-svc 3000)
curl -fsS "http://$orders_address/health" | jq -e '.status == "ok"'
curl -fsS "http://$orders_address/orders" | jq -e '.orders | length >= 3'
curl -fsS "http://$notify_address/health" | jq -e '.status == "ok"'
curl -fsS "http://$notify_address/notify" | jq -e '.status == "ok"'
docker compose logs --since 5m --no-color notify-svc | grep 'health request' >/dev/null
echo "Local MySQL, endpoints, non-root users and notification logs verified"
