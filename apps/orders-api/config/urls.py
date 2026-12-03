from django.urls import path

from orders.views import health, order_list

urlpatterns = [
    path("health", health),
    path("orders", order_list),
    path("orders/", order_list),
    path("orders/health", health),
]
