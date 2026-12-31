# The part of tests/sign-out.nix about a sign-up that somebody broke into.
with subtest("links that a broken-in sign-up leaves in its folder never lead root out of it"):
    def as_sign_up(command: str) -> None:
        home.succeed(f"cd /var/lib/signup && runuser -u signup -- sh -c '{command}'")

    home.succeed("echo mine > /root/file")
    as_sign_up("mv signup.db kept.db && ln -s /root/new signup.db")
    home.execute("systemctl restart signup.service")
    home.fail("test -e /root/new")
    as_sign_up("mv kept.db signup.db")
    home.succeed("systemctl restart signup.service")

    # A failed sign-out is where root writes there
    home.succeed("systemctl stop docker-paperless.service")
    as_sign_up("ln -s /root/file sign-out.tmp && ln -s /root/file sign-out")
    home.wait_until_succeeds("test ! -L /var/lib/signup/sign-out && grep documents /var/lib/signup/sign-out", timeout=180)
    assert home.succeed("stat -c %U /root/file; cat /root/file").split() == ["root", "mine"]
