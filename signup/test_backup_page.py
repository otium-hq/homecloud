"""The backup pages. The door itself, the QR code and a real restore are in tests/backup-page.nix, Backblaze in tests/backup-online.nix."""

import base64
import re
from collections.abc import Callable

import pytest
from fastapi import APIRouter, FastAPI, Request
from fastapi.testclient import TestClient

from backup_page import PATH, owner_routes, restore_routes, setup_routes
from sign_in import SignIn

SHEET = "RESTIC_REPOSITORY=s3:https://s3.example.com/home\nAWS_SECRET_ACCESS_KEY=abcd/fgh+==\nRESTIC_PASSWORD=0123456789"


class Root:
    """Stands in for the server's door: gives the answers in order and keeps what was asked."""

    def __init__(self, *answers: str) -> None:
        """Take the answers to give."""
        self.answers = list(answers)
        self.asked: list[tuple[str, ...]] = []

    def __call__(self, *lines: str) -> str:
        """Answer one request."""
        self.asked.append(lines)
        return self.answers.pop(0)


def _any_host(_: Request) -> None:
    """Whose name the browser asked for is code_page.py's to check."""


def _client(root: Root, routes: Callable[..., APIRouter] = setup_routes) -> TestClient:
    app = FastAPI()
    app.include_router(routes("the-code", _any_host, root))
    return TestClient(app)


def test_a_wrong_key_says_so_and_keeps_what_was_typed() -> None:
    """The owner fixes one field instead of finding all four again; stray spaces never reach the server."""
    # Arrange
    root = Root("no: the storage service refused the key", "")
    form = {"code": "the-code", "endpoint": " s3.example.com", "bucket": "home", "key_id": "id\n", "secret": "ab cd"}

    # Act
    page = _client(root).post("/backup/use", data=form)

    # Assert
    assert root.asked[0] == ("use s3", "s3.example.com", "home", "id", "abcd")
    assert "The storage service refused the key" in page.text
    assert 'value="home"' in page.text
    assert page.headers["cache-control"] == "no-store"


def test_an_agents_proposal_shows_its_whole_address() -> None:
    """The owner sees where it would go and what it replaces; what they typed themselves wins."""
    # Arrange
    plan = "s3:https://s3.old.example/home\ns3.new.example\nother<b>"
    root = Root("yes: last backed up today", plan, "no: the storage service refused the key", plan)
    typed = {"code": "the-code", "endpoint": "s3.mine.example", "bucket": "mine", "key_id": "id", "secret": "s"}

    # Act
    first = _client(root).get("/backup").text
    second = _client(root).post("/backup/use", data=typed).text

    # Assert
    assert "s3:https://s3.old.example/home" in first
    assert "https://s3.new.example/other&lt;b&gt;" in first
    assert 'value="s3.new.example"' in first
    assert 'value="s3.mine.example"' in second


def _phone(root: Root) -> TestClient:
    """The owner's phone, at openclaw.<domain>."""
    app = FastAPI()
    app.include_router(owner_routes(SignIn("five words", (PATH,), wait=0), root))
    return TestClient(app, base_url="https://openclaw.example.org")


def test_the_homes_password_opens_the_page_and_a_master_key_gives_the_sheet() -> None:
    """Nothing is asked of the server before; afterwards the key goes there once, without the spaces of a paste."""
    # Arrange
    root = Root("no: no backup is set up", "", "yes: it can write there", SHEET)
    phone = _phone(root)
    key = {"master_id": "id ", "master_key": "ma ster\n"}
    strangers = [phone.get("/backup").text, *(phone.post(f"/backup/{path}", data=key).text for path in ("backblaze", "use", "use-drive", "sheet"))]

    # Act
    asked_by_strangers = list(root.asked)
    first = phone.post("/backup/sign-in", data={"password": "five words"}).text
    sheet = phone.post("/backup/backblaze", data=key).text

    # Assert
    assert asked_by_strangers == [] and all('type="password"' in page for page in strangers)
    assert 'name="master_key"' in first
    assert root.asked[2] == ("use backblaze", "id", "master")
    assert "0123 4567 89" in sheet


def test_a_refused_master_key_is_not_shown_again() -> None:
    """Its ID is, so the owner only pastes the other one."""
    # Arrange
    root = Root("no: the storage service refused the key", "")

    # Act
    page = _client(root).post("/backup/backblaze", data={"code": "the-code", "master_id": "my-id", "master_key": "hush"}).text

    # Assert
    assert "The storage service refused the key" in page and 'value="my-id"' in page and "hush" not in page


def test_the_phone_can_keep_the_sheet_as_a_file() -> None:
    """It opens years later, without this home: the picture, the text, and its accents."""
    # Arrange
    page = _client(Root(SHEET)).post("/backup/sheet", data={"code": "the-code"}, headers={"accept-language": "es"}).text

    # Act
    file = base64.b64decode(re.findall(r'href="data:text/html;base64,(.+?)"', page)[0]).decode()

    # Assert
    assert "<svg" in file and "0123 4567 89" in file and "recuperación" in file
    assert '<meta charset="utf-8">' in file and "href=" not in file


@pytest.mark.parametrize("path", ["backblaze", "use", "use-drive", "sheet"])
def test_a_website_cannot_ask_for_anything(path: str) -> None:
    """It can make a browser post here, but it doesn't know the code."""
    # Arrange
    root = Root()

    # Act
    replies = [_client(root).post(f"/backup/{path}", data=data).status_code for data in ({}, {"code": "guess"})]

    # Assert
    assert (replies, root.asked) == ([403, 403], [])


def test_the_printed_sheet_can_be_typed_back() -> None:
    """Typed with its spaces, it reaches the server as the sheet it was printed from."""
    # Arrange
    root = Root(SHEET)
    printed = _client(root).post("/backup/sheet", data={"code": "the-code"}).text
    typed = "\n".join(part.split("</code>")[0] for part in printed.split("<code>")[1:])
    new_server = Root("no: the storage service doesn't answer")

    # Act
    _client(new_server, restore_routes).post("/backup/restore", data={"code": "the-code", "sheet": typed})

    # Assert
    assert "0123 4567 89" in typed
    assert new_server.asked == [("restore", *SHEET.splitlines())]


def test_a_restore_that_stopped_halfway_shows_the_form_again() -> None:
    """The owner reads why, and can try with another sheet or the same one."""
    # Arrange
    root = Root("no: the home is coming back; it stopped halfway and tries again by itself. Reason: part of the backup is damaged")

    # Act
    page = _client(root, restore_routes).get("/backup").text

    # Assert
    assert "Reason: part of the backup is damaged" in page
    assert '<textarea name="sheet"' in page


def test_a_spanish_browser_gets_the_page_and_the_answer_in_spanish() -> None:
    """The server words its answers once; the page asks it for the Spanish."""
    # Arrange
    root = Root("no: the storage service refused the key", "", "el servicio de almacenamiento rechazó la clave")
    form = {"code": "the-code", "endpoint": "s3.example.com", "bucket": "home", "key_id": "id", "secret": "s"}

    # Act
    page = _client(root).post("/backup/use", data=form, headers={"accept-language": "es-US,es;q=0.9,en;q=0.8"})

    # Assert
    assert root.asked[-1] == ("spanish", "the storage service refused the key")
    assert "El servicio de almacenamiento rechazó la clave" in page.text
    assert "Hoja de recuperación" in page.text


def test_a_browser_does_not_translate_the_sheet() -> None:
    """A translated line would be printed, and years later the backup wouldn't open."""
    # Arrange
    root = Root(SHEET)

    # Act
    page = _client(root).post("/backup/sheet", data={"code": "the-code"}, headers={"accept-language": "es"}).text

    # Assert
    assert '<html lang="es">' in page
    assert '<p translate="no"><code>RESTIC_REPOSITORY=' in page
