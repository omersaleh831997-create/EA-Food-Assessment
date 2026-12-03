from unittest.mock import call, patch

from django.core.management import CommandError, call_command
from django.db import OperationalError
from django.test import TestCase

from .models import Order


class EndpointTests(TestCase):
    def test_health(self):
        response = self.client.get("/health")
        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.json()["status"], "ok")

    def test_orders_reads_records(self):
        Order.objects.create(reference="TEST-1", item="Soup", quantity=2)
        response = self.client.get("/orders")
        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.json()["orders"][0]["item"], "Soup")
        self.assertEqual(self.client.get("/orders/").status_code, 200)

    def test_health_database_failure(self):
        with patch("orders.views.connection.cursor", side_effect=OperationalError("private")):
            response = self.client.get("/health")
        self.assertEqual(response.status_code, 503)
        self.assertNotIn("private", response.content.decode())

    def test_orders_database_failure(self):
        with patch("orders.views.Order.objects.values", side_effect=OperationalError("private")):
            response = self.client.get("/orders")
        self.assertEqual(response.status_code, 503)
        self.assertEqual(response.json(), {"error": "database unavailable"})

    def test_host_validation_and_alb_probe(self):
        self.assertEqual(self.client.get("/orders", HTTP_HOST="evil.invalid").status_code, 400)
        self.assertEqual(self.client.get("/health", HTTP_HOST="10.0.10.5:8000").status_code, 200)
        self.assertEqual(self.client.get("/orders/health").status_code, 200)

    def test_methods_and_seed_idempotency(self):
        self.assertEqual(self.client.post("/orders").status_code, 405)
        self.assertEqual(self.client.post("/health").status_code, 405)
        call_command("seed_orders")
        call_command("seed_orders")
        self.assertEqual(Order.objects.count(), 3)


class MigrationCommandTests(TestCase):
    def test_release_migration_rejects_non_mysql(self):
        with self.assertRaisesMessage(CommandError, "require MySQL"):
            call_command("migrate_release")

    def test_busy_lock_does_not_migrate(self):
        with patch("orders.management.commands.migrate_release.connection") as db, patch(
            "orders.management.commands.migrate_release.call_command"
        ) as command:
            db.vendor = "mysql"
            cursor = db.cursor.return_value.__enter__.return_value
            cursor.fetchone.return_value = (0,)
            with self.assertRaisesMessage(CommandError, "Another database migration"):
                call_command("migrate_release")
            command.assert_not_called()
            cursor.execute.assert_called_once_with(
                "SELECT GET_LOCK(%s, 0)", ["ea-food-schema-migration"]
            )

    def test_migration_and_seed_share_one_lock(self):
        with patch("orders.management.commands.migrate_release.connection") as db, patch(
            "orders.management.commands.migrate_release.call_command"
        ) as command:
            db.vendor = "mysql"
            cursor = db.cursor.return_value.__enter__.return_value
            cursor.fetchone.return_value = (1,)
            call_command("migrate_release", seed=True)
            self.assertEqual(command.call_args_list, [
                call("migrate", interactive=False), call("seed_orders")
            ])
            cursor.execute.assert_called_with(
                "SELECT RELEASE_LOCK(%s)", ["ea-food-schema-migration"]
            )

    def test_failed_migration_releases_lock_and_does_not_seed(self):
        with patch("orders.management.commands.migrate_release.connection") as db, patch(
            "orders.management.commands.migrate_release.call_command",
            side_effect=CommandError("migration failed"),
        ) as command:
            db.vendor = "mysql"
            cursor = db.cursor.return_value.__enter__.return_value
            cursor.fetchone.return_value = (1,)
            with self.assertRaisesMessage(CommandError, "migration failed"):
                call_command("migrate_release", seed=True)
            command.assert_called_once_with("migrate", interactive=False)
            cursor.execute.assert_called_with(
                "SELECT RELEASE_LOCK(%s)", ["ea-food-schema-migration"]
            )
