# The part of tests/agents.nix about what the owner sees while an agent works.
with part("the owner sees that Mercury is typing, then the answer, and nothing in between"):
    seen = f"sync?filter={quote(json.dumps({'room': {'rooms': [chats['mercury']]}}))}"
    news = call(owner, "GET", seen)["next_batch"]
    event = say(owner, chats["mercury"], "call session_status {} but first say One moment.")
    typing = False
    end = time.monotonic() + 120
    while not typing and time.monotonic() < end:
        update = call(owner, "GET", f"{seen}&since={news}&timeout=5000")
        news = update["next_batch"]
        for room in update.get("rooms", {}).get("join", {}).values():
            typing |= any("@mercury:example.org" in e["content"].get("user_ids", []) for e in room["ephemeral"]["events"])
    hears(chats["mercury"], event, "heard:")
    assert typing
    assert any(m.get("tool_calls") and "One moment." in str(m["content"]) for m in requests()[-1]["request"]["messages"])  # Mercury did say it
    assert len(since(chats["mercury"], event)) == 1, since(chats["mercury"], event)

with part("an emergency number reaches the owner before the reminder they asked for is set"):
    # Reason: number-first-plugin needs OpenClaw to keep a message before it starts the message's tools. Its docs don't promise
    # that order, so after an update that changes it this fails
    plan = {"action": "plan", "names": ["doctor"]}
    tomorrow = home.succeed("TZ=America/Chicago date -d 'tomorrow 8:00' +%Y-%m-%dT%H:%M").strip()
    job = {"name": "doctor", "schedule": {"kind": "at", "at": tomorrow}, "payload": {"kind": "agentTurn", "message": "call her doctor"}}
    remind = f"call automations {json.dumps(plan)} call automations {json.dumps({'action': 'add', 'job': job})}"
    listed = "docker exec openclaw node dist/index.js cron list --all --json"
    event = say(owner, chats["mercury"], f"{remind} but first say Call 911 now.")
    hears(chats["mercury"], event, "Call 911 now.")
    assert since(chats["mercury"], event) == ["Call 911 now."], since(chats["mercury"], event)
    assert "doctor" not in home.succeed(listed)
    event = say(owner, chats["mercury"], remind)  # they wrote back
    hears(chats["mercury"], event, "doctor")
    assert "doctor" in home.succeed(listed)
