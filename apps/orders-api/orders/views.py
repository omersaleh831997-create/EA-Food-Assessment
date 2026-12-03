import logging

from django.db import DatabaseError, connection
from django.http import JsonResponse
from django.views.decorators.http import require_GET

from .models import Order

logger = logging.getLogger(__name__)


@require_GET
def health(request):
    try:
        with connection.cursor() as cursor:
            cursor.execute("SELECT 1")
    except DatabaseError:
        logger.error("Database readiness check failed")
        return JsonResponse({"status": "unavailable"}, status=503)
    return JsonResponse({"status": "ok", "service": "orders-api"})


@require_GET
def order_list(request):
    try:
        # Bounded response keeps this demonstration API small and predictable.
        records = list(Order.objects.values("id", "reference", "item", "quantity")[:100])
    except DatabaseError:
        logger.error("Unable to retrieve orders: database unavailable")
        return JsonResponse({"error": "database unavailable"}, status=503)
    logger.info("Retrieved %s orders", len(records))
    return JsonResponse({"orders": records})
