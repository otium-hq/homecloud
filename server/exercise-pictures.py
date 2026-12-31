"""Runs in wger's shell. Gives wger's exercises the pictures its image brings. Again is fine: a picture that's there already stays."""

import json
from pathlib import Path
from types import SimpleNamespace

from wger.exercises.models import Exercise, ExerciseImage

FOLDER = Path("/home/wger/exercise-pictures")

# Reason: wger answers before it has loaded them, and then nothing here would get a picture and it would look done. One is
# enough to ask for: they come in one transaction. Some in images.json aren't in wger at all
assert Exercise.objects.exists(), "wger hasn't loaded its exercises yet"

for picture in json.loads((FOLDER / "images.json").read_text()):
    exercise = Exercise.objects.filter(uuid=picture["exercise_uuid"]).first()
    if exercise and not ExerciseImage.objects.filter(uuid=picture["uuid"]).exists():
        # Reason: wger's own function wants a download's reply
        ExerciseImage.from_json(exercise, SimpleNamespace(content=(FOLDER / picture["image"]).read_bytes()), picture)
