from unittest.mock import patch

from django.core.management import call_command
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
