from .settings import *  # noqa: F403

# Fast unit tests; Compose integration validation separately exercises real MySQL.
DATABASES = {"default": {"ENGINE": "django.db.backends.sqlite3", "NAME": ":memory:"}}
ALLOWED_HOSTS = ["testserver", "localhost", "127.0.0.1"]
