from django.core.management.base import BaseCommand

from orders.models import Order


class Command(BaseCommand):
    help = "Idempotently create three demonstration orders"

    def handle(self, *args, **options):
        for reference, item, quantity in [
            ("DEMO-001", "Vegetable bowl", 2),
            ("DEMO-002", "Chicken wrap", 1),
            ("DEMO-003", "Fruit salad", 3),
        ]:
            Order.objects.get_or_create(
                reference=reference, defaults={"item": item, "quantity": quantity}
            )
        self.stdout.write("Sample orders ready")
