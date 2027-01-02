# The part of tests/agents.nix about a new release's words.
MINERVA, ATLAS = "/var/lib/openclaw/state/workspace-mind", "/var/lib/openclaw/state/workspace-body"
# Her interview is still to come, his is over
home.succeed(f"echo '- Sleeps badly' > {MINERVA}/MEMORY.md && chown 1000:1000 {MINERVA}/MEMORY.md && rm {ATLAS}/BOOTSTRAP.md")

with part("an update brings new words and leaves the owner's alone"):
    theirs = {"USER.md": "- Likes tea", "MEMORY.md": "- Bins go out on Monday", "IDENTITY.md": "- Name: Jeeves", "skills/tea/SKILL.md": "---\nname: tea\ndescription: How the owner takes tea\n---"}
    for file, words in theirs.items():
        home.succeed(f"cd {MERCURY} && mkdir -p $(dirname {file}) && echo '{words}' > {file} && chown -R 1000:1000 $(dirname {file})")
    home.succeed("/run/current-system/specialisation/update/bin/switch-to-configuration test")
    home.wait_until_succeeds(READY, timeout=600)
    ask("mercury", "good morning", "good morning")
    words_now = told(requests()[-1])
    for new in ["A rule from the new release.", "A skill from the new release", "How the owner takes tea"]:
        assert new in words_now, words_now
    assert "Name: Jeeves" in words_now and "interview of the new release" not in words_now, words_now
    for file, words in theirs.items():
        assert home.succeed(f"cat {MERCURY}/{file}").strip() == words
    assert every_chat == sorted(call(owner, "GET", "joined_rooms")["joined_rooms"])

with part("an interview that's still to come asks in the new release's words, and one that's over stays over"):
    ask("minerva", "good morning", "good morning")
    assert "The interview of the new release." in told(requests()[-1]), told(requests()[-1])
    assert home.succeed(f"cat {MINERVA}/MEMORY.md").strip() == "- Sleeps badly"
    home.fail(f"test -e {ATLAS}/BOOTSTRAP.md")
