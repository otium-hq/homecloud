"""The sign-up contract the phone depends on."""

import json
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import pytest
from fastapi.testclient import TestClient

from signup import create_app

TOKEN = "t" * 32
PHONE = "p" * 32
OTHER_PHONE = "o" * 32
NTFY = {"ntfy_url": "https://ntfy.example.org", "ntfy_password": "secret"}
CHAT = {"chat_password": "secret"}


def home(folder: Path, sign_ins: dict[str, dict[str, str]]) -> TestClient:
    """Start sign-up on a home with these services; the same folder is the same home."""
    settings = folder / "settings.json"
    settings.write_text(json.dumps({"token": TOKEN, "sign_ins": sign_ins}))
    return TestClient(create_app(settings, folder / "signup.db"))


@pytest.fixture
def client(tmp_path: Path) -> TestClient:
    """A home that nobody has signed up to."""
    return home(tmp_path, {"ntfy": NTFY})


def test_phone_gets_its_sign_ins_again_after_a_lost_reply(client: TestClient) -> None:
    """The same token and key always get the same answer."""
    # Arrange
    body = {"token": TOKEN, "phone_key": PHONE}

    # Act
    replies = [client.post("/enrol", json=body) for _ in range(2)]

    # Assert
    assert [(r.status_code, r.json()) for r in replies] == [(200, NTFY)] * 2


def test_wrong_token_is_refused_and_claims_nothing(client: TestClient) -> None:
    """A stranger's guess doesn't lock out the real phone."""
    # Act
    guess = client.post("/enrol", json={"token": "x" * 32, "phone_key": OTHER_PHONE})
    real = client.post("/enrol", json={"token": TOKEN, "phone_key": PHONE})

    # Assert
    assert (guess.status_code, real.status_code) == (403, 200)


def test_only_one_of_many_phones_at_once_gets_in(client: TestClient) -> None:
    """Claiming the token is atomic."""
    # Arrange
    bodies = [{"token": TOKEN, "phone_key": f"{n:032}"} for n in range(16)]

    # Act
    with ThreadPoolExecutor(len(bodies)) as pool:
        codes = list(pool.map(lambda body: client.post("/enrol", json=body).status_code, bodies))

    # Assert
    assert sorted(codes) == [200] + [409] * 15


def test_done_closes_the_sign_ins_for_good(client: TestClient) -> None:
    """Only the phone that signed up can close its sign-ins, and it can say so twice."""
    # Arrange
    body = {"token": TOKEN, "phone_key": PHONE}
    client.post("/enrol", json=body)

    # Act
    client.post("/done", json={"phone_key": OTHER_PHONE})
    before = client.post("/enrol", json=body).json()
    done = [client.post("/done", json={"phone_key": PHONE}).status_code for _ in range(2)]
    after = client.post("/enrol", json=body)

    # Assert
    assert (before, done) == (NTFY, [204, 204])
    assert (after.status_code, after.json()) == (200, {})


def test_a_service_added_later_reaches_a_phone_that_was_done(tmp_path: Path) -> None:
    """The phone gets only the new sign-in, even when the home's token has since changed."""
    # Arrange
    old = home(tmp_path, {"ntfy": NTFY})
    old.post("/enrol", json={"token": TOKEN, "phone_key": PHONE})
    old.post("/done", json={"phone_key": PHONE})
    updated = home(tmp_path, {"ntfy": NTFY, "chat": CHAT})

    # Act
    reply = updated.post("/enrol", json={"token": "n" * 32, "phone_key": PHONE})

    # Assert
    assert (reply.status_code, reply.json()) == (200, CHAT)


def test_done_leaves_open_what_the_phone_never_got(tmp_path: Path) -> None:
    """A service added between /enrol and /done isn't lost."""
    # Arrange
    body = {"token": TOKEN, "phone_key": PHONE}
    home(tmp_path, {"ntfy": NTFY}).post("/enrol", json=body)
    updated = home(tmp_path, {"ntfy": NTFY, "chat": CHAT})

    # Act
    updated.post("/done", json={"phone_key": PHONE})
    reply = updated.post("/enrol", json=body)

    # Assert
    assert reply.json() == CHAT
