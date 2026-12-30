"""Runs in wger's shell. Copies each food of foods-es.tsv to an entry with its Spanish name. Again is fine: a copy is found by its number."""

from uuid import uuid4

from django.db import transaction
from wger.core.models import Language
from wger.nutrition.models import Ingredient

SPANISH = Language.objects.get(short_name="es")

with transaction.atomic(), open("/foods/es.tsv", encoding="utf-8") as names:
    for line in names:
        number, name, _ = line.split("\t")
        food = Ingredient.objects.get(source_name="USDA", remote_id=number)
        copy = Ingredient.objects.filter(source_name="USDA", remote_id=f"{number}-es").first()
        food.pk, food.uuid = (copy.pk, copy.uuid) if copy else (None, uuid4())
        food._state.adding = copy is None
        food.remote_id, food.language, food.name = f"{number}-es", SPANISH, name
        food.save()
