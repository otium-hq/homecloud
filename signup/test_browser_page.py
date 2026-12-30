"""The page that opens Mercury's browser. OpenClaw's own answers and a real browser are in tests/browser-page.nix."""

from collections.abc import Callable
from urllib.parse import parse_qs, urlsplit

import pytest
from fastapi import FastAPI
from fastapi.testclient import TestClient

from browser_page import PATH, browser_routes
from sign_in import SignIn

HOME = "https://openclaw.example.org"
PASSWORD = "five words that nobody guesses"


def openclaw() -> dict:
    """The door's answer with a page open in the browser."""
    return {"tab": "SHOP", "token": "once"}


def client(password: str = PASSWORD, ask: Callable[[], dict] = openclaw) -> TestClient:
    """The owner's phone."""
    app = FastAPI()
    app.include_router(browser_routes(SignIn(password, (PATH,), wait=0), "example.org", ask))
    return TestClient(app, base_url=HOME, follow_redirects=False)


def test_the_password_opens_the_browser_and_is_asked_once() -> None:
    """A phone that signed in once goes straight to the tab, each time with a new token."""
    # Arrange
    phone = client()
    assert "password" in phone.get("/take-control").text

    # Act
    signed_in = phone.post("/take-control", data={"password": f" {PASSWORD} "})
    opened = phone.get("/take-control/open")

    # Assert
    assert signed_in.status_code == 303 and signed_in.headers["location"] == "/take-control"
    assert 'type="password"' not in phone.get("/take-control").text
    link = urlsplit(opened.headers["location"])
    assert (link.netloc, link.path) == ("openclaw.example.org", "/focus/browser")
    assert parse_qs(link.query) == {"sessionKey": ["agent:assistant:main"], "target": ["host"], "profile": ["openclaw"], "targetId": ["SHOP"]}
    assert parse_qs(link.fragment) == {"bootstrapToken": ["once"], "bootstrapProfile": ["owner"], "gatewayUrl": ["wss://openclaw.example.org"]}
    assert opened.headers["cache-control"] == "no-store"


@pytest.mark.parametrize("cookie", ["", "guess"])
def test_nobody_gets_in_without_it(cookie: str) -> None:
    """No cookie, a made-up one and a wrong password all end at the password field."""
    # Arrange
    phone = client()
    phone.cookies.set("home", cookie)

    # Act
    wrong = phone.post("/take-control", data={"password": "guess"})

    # Assert
    assert 'type="password"' in wrong.text and "set-cookie" not in wrong.headers
    assert phone.get("/take-control/open").headers["location"] == "/take-control"


def test_a_new_home_password_signs_the_old_phone_out() -> None:
    """After a sign-out the lost phone's cookie is worth nothing."""
    # Arrange
    lost = client()
    lost.post("/take-control", data={"password": PASSWORD})

    # Act
    after = client("another five words")
    after.cookies.set("home", lost.cookies["home"])

    # Assert
    assert after.get("/take-control/open").headers["location"] == "/take-control"


def test_with_no_page_open_it_says_so() -> None:
    """The owner tapped an old link and Mercury's browser is closed: words, in their language, and no dead end."""
    # Arrange
    phone = client(ask=lambda: {"tab": None, "token": "once"})
    phone.post("/take-control", data={"password": PASSWORD})

    # Act
    page = phone.get("/take-control/open", headers={"accept-language": "es"})

    # Assert
    assert page.status_code == 200 and "Pídeselo a Mercury" in page.text


@pytest.mark.parametrize("trouble", [ConnectionRefusedError(), ValueError("an empty answer")])
def test_while_openclaw_starts_it_asks_for_patience(trouble: Exception) -> None:
    """After a power cut the page is there minutes before Mercury is: words, in their language, and it tries again by itself."""
    # Arrange
    def starting() -> dict:
        raise trouble

    phone = client(ask=starting)
    phone.post("/take-control", data={"password": PASSWORD})

    # Act
    page = phone.get("/take-control/open", headers={"accept-language": "es"})

    # Assert
    assert page.status_code == 200 and "está arrancando" in page.text and 'http-equiv="refresh"' in page.text
