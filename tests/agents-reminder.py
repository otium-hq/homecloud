# The part of tests/agents.nix about reminders.
with part("a reminder comes at that time at home, also when the model names no time zone"):
    plan = {"action": "plan", "names": ["bins"]}  # OpenClaw saves nothing without it, in the same turn
    soon = home.succeed("TZ=America/Chicago date -d '+2 minutes' +%Y-%m-%dT%H:%M").strip()
    job = {"name": "bins", "schedule": {"kind": "at", "at": soon}, "payload": {"kind": "agentTurn", "message": "put the bins out"}}
    event = say(owner, chats["mercury"], f"call automations {json.dumps(plan)} call automations {json.dumps({'action': 'add', 'job': job})}")
    hears(chats["mercury"], event, "bins")
    event = say(owner, chats["mercury"], "thank you")
    hears(chats["mercury"], event, "put the bins out")
    time.sleep(10)
    assert str(since(chats["mercury"], event)).count("put the bins out") == 1, since(chats["mercury"], event)
    # OpenClaw keeps one that it takes for undelivered, and the agent would think that it never came
    left = home.succeed(listed)
    assert "bins" not in left, left

with part("OpenClaw refuses a time written with a space, so it can't come at the wrong hour"):
    job["name"], job["schedule"] = "spaced", {"kind": "at", "at": "2027-03-20 08:00"}  # home-time-plugin leaves this form alone
    said = say(owner, chats["mercury"], f"call automations {json.dumps(plan | {'names': ['spaced']})} call automations {json.dumps({'action': 'add', 'job': job})}")
    print("SPACED", hears(chats["mercury"], said, "heard:"))
    assert "spaced" not in home.succeed(listed)

with part("only an agent the owner writes to plans reminders, a helper can't"):
    # Reason: OpenClaw brings a reminder to the chat it was planned in, and nobody reads a helper's. Should a new release give
    # helpers the tool, theirs would get lost
    helpers = {}
    for r in requests():
        if re.search(r"agent=\w+ \| \w+=agent:\w+:subagent:", "\n".join(words for _, words in texts(r))):
            helpers[who(r)] = {tool["function"]["name"] for tool in r["request"]["tools"]}
    assert set(helpers) == {"body", "engineer"}, helpers
    assert not [agent for agent, tools in helpers.items() if "automations" in tools], helpers
