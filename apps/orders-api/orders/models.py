from django.db import models


class Order(models.Model):
    reference = models.CharField(max_length=32, unique=True)
    item = models.CharField(max_length=100)
    quantity = models.PositiveIntegerField(default=1)
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        ordering = ["id"]
