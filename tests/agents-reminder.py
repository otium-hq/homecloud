# The part of tests/agents.nix about reminders.
with part("a reminder comes at that time at home, also when the model names no time zone"):
    plan = {"action": "plan", "names": ["bins"]}  # OpenClaw saves nothing without it, in the same turn
    soon = home.succeed("TZ=America/Chicago date -d '+2 minutes' +%Y-%m-%dT%H:%M").strip()
    job = {"name": "bins", "schedule": {"kind": "at", "at": soon}, "payload": {"kind": "agentTurn", "message": "put the bins out"},
           "sessionTargetOption": "current"}  # small models make up such a field, and the reminder is set all the same
    event = say(owner, chats["mercury"], f"call automations {json.dumps(plan)} call automations {json.dumps({'action': 'add', 'job': job})}")
    hears(chats["mercury"], event, "bins")
    event = say(owner, chats["mercury"], "thank you")
    hears(chats["mercury"], event, "put the bins out")
    time.sleep(10)
    assert str(since(chats["mercury"], event)).count("put the bins out") == 1, since(chats["mercury"], event)

with part("OpenClaw refuses a time written with a space, so it can't come at the wrong hour"):
    job["name"], job["schedule"] = "spaced", {"kind": "at", "at": "2027-03-20 08:00"}  # home-time-plugin leaves this form alone
    said = say(owner, chats["mercury"], f"call automations {json.dumps(plan | {'names': ['spaced']})} call automations {json.dumps({'action': 'add', 'job': job})}")
    print("SPACED", hears(chats["mercury"], said, "heard:"))
    assert "spaced" not in home.succeed("docker exec openclaw node dist/index.js cron list --all --json")
