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

