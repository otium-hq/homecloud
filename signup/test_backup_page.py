"""The backup pages. The door itself, the QR code and a real restore are in tests/backup-page.nix."""

from collections.abc import Callable

import pytest
from fastapi import APIRouter, FastAPI, Request
from fastapi.testclient import TestClient

from backup_page import restore_routes, setup_routes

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
    root = Root("no: the storage service refused the key")
    form = {"code": "the-code", "endpoint": " s3.example.com", "bucket": "home", "key_id": "id\n", "secret": "ab cd"}

    # Act
    page = _client(root).post("/backup/use", data=form)

    # Assert
    assert root.asked == [("use s3", "s3.example.com", "home", "id", "abcd")]
    assert "The storage service refused the key" in page.text
    assert 'value="home"' in page.text
    assert page.headers["cache-control"] == "no-store"


@pytest.mark.parametrize("path", ["use", "use-drive", "sheet"])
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
