"""
Generic BaseRepository (Generics + DRY + Repository Pattern).
Concrete repositories inherit or compose this for standard CRUD while keeping
all ORM queries out of the Service and View layers.
"""

from typing import Generic, TypeVar
from django.db import models

ModelT = TypeVar("ModelT", bound=models.Model)


class BaseRepository(Generic[ModelT]):
    model: type[ModelT]

    def get_by_id(self, obj_id: int) -> ModelT | None:
        return self.model.objects.filter(pk=obj_id).first()

    def create(self, **kwargs) -> ModelT:
        return self.model.objects.create(**kwargs)

    def save(self, instance: ModelT, update_fields: list[str] | None = None) -> ModelT:
        if update_fields:
            instance.save(update_fields=update_fields)
        else:
            instance.save()
        return instance

    def delete(self, instance: ModelT) -> None:
        instance.delete()
