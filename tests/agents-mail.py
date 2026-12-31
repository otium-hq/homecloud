# The part of tests/agents.nix about Mercury and the owner's mail.
with part("Mercury reads the owner's mail as other people's words, and can only leave a draft"):
    phone.wait_for_open_port(993)
    phone.succeed("mailbox put")

    def page(path: str = "", **form: str) -> str:
        """The mail page on the owner's phone."""
        fields = "".join(f" --data-urlencode {shlex.quote(f'{name}={value}')}" for name, value in form.items())
        return phone.succeed(f"curl -sS --fail -L --cacert /tmp/ca.pem -b /tmp/jar -c /tmp/jar https://openclaw.example.org/mail{path}{fields}")

    # The home's password once, then the address and the provider's password. A wrong one saves nothing
    assert 'name="address"' in page(password=home.succeed("cat /var/lib/otium/password").strip())
    asked = page("/address", address="ada@example.net")
    assert 'name="secret"' in asked and 'name="server"' not in asked, asked
    refused = page("/connect", address="ada@example.net", secret="wrong")
    assert "didn't take that password" in refused, refused
    home.fail("test -e /var/lib/otium/mail/mailbox")
    connected = page("/connect", address="ada@example.net", secret="app-password")
    assert "can read ada@example.net" in connected, connected
    assert "app-password" not in home.succeed("journalctl --no-pager")
    # Nobody restarts OpenClaw for it. After a cold start and a crash both have to find each other again
    for how, command in {
        "connected later": "true",
        "cold start": "systemctl stop docker-openclaw.service docker-mail-mcp.service && systemctl start --no-block multi-user.target",
        "crash": "docker kill openclaw",
    }.items():
        began = time.monotonic()
        home.succeed(command)
        home.wait_until_succeeds("docker exec mail-mcp true", timeout=300)
        home.wait_until_succeeds(READY, timeout=600)
        ready = time.monotonic()
        while "Party on Friday" not in (found := use("mercury", "mail__list_emails_metadata", account_name="home", since="2026-01-01T00:00:00Z")):
            assert time.monotonic() - ready < 180, f"{how}: {found}"
            time.sleep(5)
        print(f"SECONDS mail, {how}: OpenClaw {ready - began:.0f}, then {time.monotonic() - ready:.0f}")
    assert "Source: Email" in found, found
    number = re.findall(r'"email_id":\s*"?(\d+)', found)[0]
    mail = use("mercury", "mail__get_emails_content", account_name="home", email_ids=[number])
    assert "weekday" in mail and "zeppelin" in mail and "EXTERNAL_UNTRUSTED_CONTENT" in mail, mail
    use("mercury", "mail__save_draft", account_name="home", to=["eve@example.net"], subject="Re: Party on Friday", body="I'll be there.")
    assert "I'll be there." in phone.succeed("mailbox drafts"), phone.succeed("mailbox drafts")
    # Mercury has no tool to send. The connector itself has one, and must refuse too
    sending, attaching = home.succeed("docker exec -i mail-mcp python - < MAIL_SEND").splitlines()
    # Reason: a wrong call is refused as well, and would prove nothing
    assert sending.startswith("refused:") and ("'send'" in sending or "SMTP" in sending), sending
    assert attaching.startswith("refused:") and "disabled by policy" in attaching, attaching
    failed_call = use("mercury", "mail__list_emails_metadata", account_name="nobody")
    assert "nobody" in failed_call and "EXTERNAL_UNTRUSTED_CONTENT" not in failed_call, failed_call
    # Another container of the home can't ask it
    knock = "import socket, sys; socket.create_connection((sys.argv[1], int(sys.argv[2])), 5)"
    address = home.succeed("docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' openclaw").strip()
    home.succeed(f"docker exec wger-mcp python -c '{knock}' {address} 18789")
    for place in [address, "172.17.0.1"]:
        home.fail(f"docker exec wger-mcp python -c '{knock}' {place} 8767")
    # The owner takes the mailbox away: the connector goes, with the password it held, and Mercury stays
    before = home.succeed("docker inspect -f '{{.State.StartedAt}}' openclaw")
    assert 'name="address"' in page("/disconnect", x="")
    home.fail("test -e /var/lib/otium/mail/mailbox")
    home.wait_until_fails("docker inspect mail-mcp", timeout=60)
    assert home.succeed("docker inspect -f '{{.State.StartedAt}}' openclaw") == before
    gone = use("mercury", "mail__list_emails_metadata", account_name="home")
    assert "Party on Friday" not in gone, gone
    home.wait_until_succeeds("systemctl show -P ActiveState mail-mcp.service | grep -x inactive", timeout=60)
    ask("mercury", "good evening", "good evening")
    # Reason: a running chat keeps its list of tools. That they're gone reaches him as a change to his instructions
    assert "mail__" not in told(requests()[-1]).rpartition("\n## Tooling\n")[2]
