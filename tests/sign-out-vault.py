# The part of tests/sign-out.nix about the vault for website passwords.
with subtest("a vault that can't take the new password is shut, holds nobody up, and the owner hears of it once"):
    VAULT = f"{CURL} -o /dev/null -w '%{{http_code}}' https://vault.example.org/alive"
    NOTICE = "runuser -u postgres -- psql -Atc \"SELECT count(*) FROM event_json WHERE json LIKE '%their vault is closed%'\" synapse"
    assert phone.succeed(VAULT) == "200"
    home.succeed("docker pause vaultwarden", "otium-phone sign-out")
    assert phone.succeed(VAULT) == "503"
    assert home.succeed("cat /var/lib/otium/vaultwarden/ada.new").strip() == home.succeed("cat /var/lib/otium/password").strip()
    # A new phone gets nothing about it, or it would keep a password that the vault never takes
    fifth = enrol_until(200, home.succeed("otium-phone new-code").splitlines()[0], "5" * 32)
    assert "matrix_password" in fifth and not [field for field in fifth if field.startswith("vaultwarden")], fifth.keys()
    assert home.succeed(NOTICE).strip() == "0"
    home.succeed("touch -d '2 hours ago' /var/lib/otium/vaultwarden/ada.new")
    home.wait_until_succeeds(f"{NOTICE} | grep -x 1", timeout=600)
    home.execute("systemctl restart owner-accounts.service", timeout=400)
    assert home.succeed(NOTICE).strip() == "1"
    home.succeed("docker unpause vaultwarden")
    phone.wait_until_succeeds(f"{VAULT} | grep 200", timeout=600)
    assert home.succeed("cat /var/lib/otium/vaultwarden/ada").strip() == home.succeed("cat /var/lib/otium/password").strip()
    home.wait_until_succeeds("grep vaultwarden_password /run/signup/settings.json", timeout=60)
