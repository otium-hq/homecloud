# The part of tests/agent-keys.nix about reminders. One power cut, and each agent shows one case.
def remind(agent: str, words: str, at: str) -> None:
    """Has the agent remind the owner at that time, and waits until it's set."""
    job = {"name": agent, "schedule": {"kind": "at", "at": at}, "payload": {"kind": "agentTurn", "message": words}}
    added = json.dumps({"action": "add", "job": job}).replace("take 60", "take \\u0036\\u0030")  # or setting it takes that long too
    write(agent, f"call automations {json.dumps({'action': 'plan', 'names': [agent]})} call automations {added}")
    retry(lambda _last_try: any("automation_creation_result" in content["body"] for content in said(agent)), timeout_seconds=180)

def reminded(agent: str, words: str) -> bool:
    return any(content["body"] == f"heard: {words}" for content in said(agent))

def asked(agent: str) -> list[str]:
    """The owner's messages this agent asked for, by ID, newest first."""
    return [c["m.relates_to"]["m.in_reply_to"]["event_id"] for c in said(agent) if "I was off" in c["body"]]

with subtest("a reminder just before a power cut doesn't pass for an answer, and what was answered isn't asked for"):
    due = home.succeed("TZ=America/Chicago date -d '+5 minutes' +%Y-%m-%dT%H:%M").strip()
    remind("atlas", "stretch", due)
    remind("mercury", "call the school", due)
    remind("minerva", "take 60 seconds for the bins", due)
    before = {agent: asked(agent) for agent in AGENTS}
    at_hers = "grep -aF 'take 60 seconds for the bins' /var/log/provider | grep -cF agent=mind"
    setting = int(home.succeed(f"{at_hers} || true"))  # the model got those words then too
    # The owner writes while Minerva is at hers. It goes out first, and then she starts on the message
    home.wait_until_succeeds(f"[ $({at_hers}) -gt {setting} ]", timeout=400)
    time.sleep(15)
    over_it = write("minerva", "take 100 seconds over it.")
    retry(lambda _last_try: reminded("mercury", "call the school") and reminded("atlas", "stretch"), timeout_seconds=60)
    ask("mercury", "after the school")
    retry(lambda _last_try: reminded("minerva", "take 60 seconds for the bins"), timeout_seconds=90)
    time.sleep(5)
    assert not any("heard: take 100 seconds" in content["body"] for content in said("minerva")), "too late to show anything"
    power_cut()
    up("after the reminders")
    kept = devices()
    home.wait_until_succeeds("systemctl show -P SubState agents-back.service | grep -x dead", timeout=120)
    new = {agent: asked(agent)[:len(asked(agent)) - len(before[agent])] for agent in AGENTS}
    assert new == {agent: [over_it] if agent == "minerva" else [] for agent in AGENTS}, new
