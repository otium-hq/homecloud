"""The page where the owner connects their mail. The server lookup is in test_mail_server.py, a real mailbox in tests/agents-mail.py."""

from collections.abc import Callable

import pytest
from fastapi import FastAPI
from fastapi.testclient import TestClient

from mail_page import PATH, mail_routes
from mail_server import Server
from sign_in import SignIn

SERVERS = {
    "ada@gmail.com": Server("imap.gmail.com", ("ada@gmail.com",), "google"),
    "ada@icloud.com": Server("imap.mail.me.com", ("ada", "ada@icloud.com"), "icloud"),
    "ada@outlook.com": Server("", ("ada@outlook.com",), "microsoft"),
}


class Home:
    """The door to root, and the providers: every mailbox opens with "sesame"."""

    def __init__(self) -> None:
        """No mailbox is connected."""
        self.saved: list[str] = []
        self.tried: list[tuple[str, tuple[str, ...], str]] = []

    def ask(self, word: str, *lines: str) -> str:
        """The door (server/mail-door.sh)."""
        if word != "status":
            self.saved = list(lines)
        return self.saved[0] if self.saved else ""

    def try_mailbox(self, host: str, users: tuple[str, ...], password: str) -> str | None:
        """The provider's answer: the user name that worked."""
        self.tried.append((host, users, password))
        if host == "imap.down.example":
            raise OSError
        return users[-1] if password == "sesame" else None


def client(home: Home, language: str = "en", signed_in: bool = True, find: Callable[[str], Server | None] = SERVERS.get) -> TestClient:
    """The owner's phone."""
    app = FastAPI()
    app.include_router(mail_routes(SignIn("five words", (PATH,), wait=0), home.ask, find, home.try_mailbox))
    phone = TestClient(app, base_url="https://openclaw.example.org", headers={"accept-language": language})
    if signed_in:
        phone.post(PATH, data={"password": "five words"})
    return phone


def test_an_address_and_a_password_connect_a_mailbox_and_one_button_takes_it_away() -> None:
    """Google shows its app password with spaces, and they don't count."""
    # Arrange
    home = Home()
    phone = client(home)

    # Act
    steps = phone.post("/mail/address", data={"address": " ada@gmail.com "}).text
    connected = phone.post("/mail/connect", data={"address": "ada@gmail.com", "secret": "ses ame"}).text

    # Assert
    assert "myaccount.google.com/apppasswords" in steps and "Advanced Protection" in steps and "account.apple.com" not in steps
    assert home.saved == ["ada@gmail.com", "ada@gmail.com", "sesame", "imap.gmail.com"]
    assert "ada@gmail.com" in connected and "sesame" not in connected and "Disconnect" in connected
    phone.post("/mail/disconnect")
    assert home.saved == [] and 'name="address"' in phone.get("/mail").text


def test_what_is_saved_is_the_user_name_that_worked() -> None:
    """Apple takes the name for some, and the whole address for others."""
    # Arrange
    home = Home()

    # Act
    client(home).post("/mail/connect", data={"address": "ada@icloud.com", "secret": "sesame"})

    # Assert
    assert home.saved[1] == "ada@icloud.com"


def test_microsoft_is_told_before_anyone_types_a_password() -> None:
    """It takes none, so there's no field for one."""
    # Act
    page = client(Home(), "es").post("/mail/address", data={"address": "ada@outlook.com"}).text

    # Assert
    assert "Microsoft" in page and "no funcionan" in page and 'name="secret"' not in page


def test_a_refused_password_saves_nothing_and_says_what_to_check() -> None:
    """The provider's own steps stay on the page."""
    # Arrange
    home = Home()

    # Act
    page = client(home).post("/mail/connect", data={"address": "ada@gmail.com", "secret": "my real password"}).text

    # Assert
    assert home.saved == [] and "didn't take" in page and "apppasswords" in page and "my real password" not in page


def test_an_unknown_provider_asks_for_the_server_and_a_dead_one_says_so() -> None:
    """The third field only shows up when nobody knows the server."""
    # Arrange
    home = Home()
    phone = client(home)
    typed = {"address": "ada@example.org", "secret": "sesame"}

    # Act
    asked = phone.post("/mail/address", data={"address": "ada@example.org"}).text
    down = phone.post("/mail/connect", data=typed | {"server": "imap.down.example"}).text
    refused = phone.post("/mail/connect", data=typed | {"server": "imap.example.org", "secret": "wrong"}).text
    phone.post("/mail/connect", data=typed | {"server": "IMAP.example.org "})

    # Assert
    assert 'name="server"' in asked and "doesn't answer" in down
    assert "IMAP switched off" in refused
    assert home.saved == ["ada@example.org", "ada@example.org", "sesame", "imap.example.org"]


def test_a_home_without_internet_says_so() -> None:
    """The owner can't know the server's name, and doesn't have to."""
    # Arrange
    def offline(address: str) -> Server | None:
        raise OSError

    # Act
    page = client(Home(), find=offline).post("/mail/address", data={"address": "ada@example.org"}).text

    # Assert
    assert "can't reach the internet" in page and 'value="ada@example.org"' in page and 'name="server"' not in page


@pytest.mark.parametrize("address", ["ada", "ada@-x", "<b>@example.org", "ada@example.org\nx"])
def test_what_is_no_address_goes_nowhere(address: str) -> None:
    """Back to the field, with what's wrong."""
    # Arrange
    home = Home()

    # Act
    page = client(home).post("/mail/connect", data={"address": address, "secret": "sesame", "server": "imap.example.org"}).text

    # Assert
    assert home.tried == [] and home.saved == [] and 'name="address"' in page and "<b>" not in page


@pytest.mark.parametrize("place", ["address", "connect", "disconnect"])
def test_nobody_gets_past_the_homes_password(place: str) -> None:
    """A stranger ends at the password field, and changes nothing."""
    # Arrange
    home = Home()
    home.saved = ["ada@gmail.com"]

    # Act
    page = client(home, signed_in=False).post(f"/mail/{place}", data={"address": "eve@gmail.com", "secret": "sesame"}).text

    # Assert
    assert 'name="password"' in page and "ada@gmail.com" not in page and home.saved == ["ada@gmail.com"]
