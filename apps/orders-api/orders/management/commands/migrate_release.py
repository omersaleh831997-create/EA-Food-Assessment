from django.core.management import BaseCommand, CommandError, call_command
from django.db import connection


class Command(BaseCommand):
    help = "Run release migrations under a MySQL advisory lock, optionally seeding demo data"

    def add_arguments(self, parser):
        parser.add_argument("--seed", action="store_true")

    def handle(self, *args, **options):
        if connection.vendor != "mysql":
            raise CommandError("Release migrations require MySQL")
        # This connection-scoped lock also protects against an orphaned ECS task
        # or a manual invocation outside GitHub's workflow concurrency control.
        lock_name = "ea-food-schema-migration"
        with connection.cursor() as cursor:
            cursor.execute("SELECT GET_LOCK(%s, 0)", [lock_name])
            if cursor.fetchone()[0] != 1:
                raise CommandError("Another database migration is running; retry after it stops")
        try:
            call_command("migrate", interactive=False)
            if options["seed"]:
                call_command("seed_orders")
        finally:
            with connection.cursor() as cursor:
                cursor.execute("SELECT RELEASE_LOCK(%s)", [lock_name])
