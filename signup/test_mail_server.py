"""What we take from pim-discovery's answer. Its lookup itself runs in tests/agents-mail.py."""

import json

import pytest

from mail_server import Server, find


def entry(host: str, username: str | None = "home@example.org", port: int = 993, security: str = "tls", auth: tuple[str, ...] = ("password",)) -> dict:
    """One of its answers."""
    return {"service": "imap", "endpoint": {"tcp": {"host": host, "port": port, "security": security}}, "username": username, "auth": list(auth)}


@pytest.mark.parametrize(("found", "server"), [
    (entry("imap.example.net"), Server("imap.example.net", ("ada@example.org", "ada"), "")),
    (entry("imap.example.net", username=None, auth=()), Server("imap.example.net", ("ada@example.org", "ada"), "")),
    (entry("imap.mail.me.com", username="home"), Server("imap.mail.me.com", ("ada", "ada@example.org"), "icloud")),
    (entry("imap.gmail.com"), Server("imap.gmail.com", ("ada@example.org", "ada"), "google")),
    (entry("outlook.office365.com", auth=("bearer",)), Server("outlook.office365.com", ("ada@example.org", "ada"), "microsoft")),
])
def test_the_made_up_address_becomes_the_owners(found: dict, server: Server) -> None:
    """Also behind an own domain, and it never hears the real one."""
    # Arrange
    asked: list[str] = []
    others = [{"service": "jmap", "endpoint": {"http": "https://example.net"}, "username": None, "auth": []}, entry("imap.example.net", port=143, security="starttls")]

    # Act
    got = find("ada@example.org", lambda domain: asked.append(domain) or json.dumps([*others, found]))

    # Assert
    assert got == server and asked == ["example.org"]


@pytest.mark.parametrize("answer", [[], [entry("imap.example.net", auth=("bearer",))]])
def test_nothing_found_and_no_way_in_with_a_password_are_the_same(answer: list[dict]) -> None:
    """The page asks for the server's name then."""
    assert find("ada@example.org", lambda domain: json.dumps(answer)) is None
