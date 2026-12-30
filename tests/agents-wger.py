# The part of tests/agents.nix about Atlas and wger, the owner's readings, workouts and food. It comes after the switch to a model in the home: the redactor takes a tool's name in a message for a person's.
with part("Atlas sees what the cuff and the scale sent, and what he writes down is the owner's"):
    token = home.succeed("cat /var/lib/otium/wger/ada.token").strip()
    wger = f"curl -sS --fail -H 'Authorization: Token {token}' {WGER}"
    reading = {"device_id": "ad-cuff", "source": "ble", "recorded_at": "2026-12-16T12:00:00Z", "metrics": [
        {"key": "blood_pressure_systolic", "value": 122, "unit": "mmHg"}, {"key": "blood_pressure_diastolic", "value": 78, "unit": "mmHg"}]}
    scale = {"device_id": "renpho-scale", "source": "ble", "recorded_at": "2026-12-16T07:00:00Z", "metrics": [
        {"key": "body_weight", "value": 82, "unit": "kg"}, {"key": "skeletal_muscle_percent", "value": 41.5, "unit": "%"},
        {"key": "visceral_fat", "value": 9, "unit": "level"}]}
    for envelope in (reading, scale):
        home.succeed(f"{wger}/measurement/ingest/ --json '{json.dumps(envelope)}'")
    pressure = use("atlas", "wger__get_blood_pressure_history")
    assert "122" in pressure, pressure
    categories = use("atlas", "wger__list_measurement_categories")
    assert "Visceral fat" in categories, categories
    use("atlas", "wger__log_body_weight", weight=180)  # the home is in Chicago
    stored = home.succeed("runuser -u postgres -- psql wger -Atc \"select value::int, extra_data->>'unit' from measurements_measurement where extra_data->>'unit' in ('kg', 'lb') order by 1\"")
    assert stored.split() == ["82|kg", "180|lb"], stored

with part("Atlas still reaches the readings after a lost phone was signed out"):
    home.succeed("otium-phone sign-out")
    owner = login("ada")
    home.wait_for_unit("docker-wger-mcp.service")
    home.wait_until_succeeds("curl -s -o /dev/null http://172.17.0.1:8765/mcp", timeout=60)  # started, but it needs a moment to listen
    use("atlas", "wger__log_body_weight", weight=181)
    stored = home.succeed("runuser -u postgres -- psql wger -Atc \"select value::int from measurements_measurement where extra_data->>'unit' = 'lb'\"")
    assert "181" in stored, stored
