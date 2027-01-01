# The part of tests/agents.nix about what Mercury offers in the first days, before the owner has written a word. planned is what jobs() said right after the greeting.
with part("the offers of the first days are planned with the greeting, and only once"):
    days = [home.succeed(f"TZ=America/Chicago date -d '{job['day'] - 1} days {job['time']}' +%s").strip() + "000" for job in INTRO]
    assert [(job["name"], str(job["state"]["nextRunAtMs"])) for job in planned] == [(job["name"], day) for job, day in zip(INTRO, days)], planned
    assert "- Still to come: intro-backup, intro-tea." in home.succeed(f"cat {MERCURY}/USER.md")
    home.succeed("rm /var/lib/otium/matrix/mercury.hello && systemctl restart mercury-hello.service")
    home.wait_until_succeeds("test -e /var/lib/otium/matrix/mercury.hello", timeout=120)
    assert [job["id"] for job in jobs()] == [job["id"] for job in planned]
    home.succeed(f"docker exec openclaw node dist/index.js cron run {planned[0]['id']}")
    hears(chats["mercury"], "", INTRO[0]["message"])
    time.sleep(10)
    assert str(since(chats["mercury"], "")).count("intro-backup isn't under") == 1, since(chats["mercury"], "")
    # Mercury drops an offer when the owner brings it up first
    say(owner, chats["mercury"], f"call automations {json.dumps({'action': 'remove', 'jobId': planned[1]['id']})}")
    retry(lambda _last_try: planned[1]["id"] not in [job["id"] for job in jobs()], timeout_seconds=60)
with part("every agent knows that the owner speaks Spanish, and can write more about them there"):
    for agent in ["assistant", "body", "engineer", "mind"]:
        file = f"workspace-{agent}/USER.md"
        assert home.succeed(f"cat /var/lib/openclaw/state/{file}").splitlines().count("- Language: Spanish") == 1, agent
        home.succeed(f"docker exec openclaw test -w /home/node/.openclaw/{file}")
