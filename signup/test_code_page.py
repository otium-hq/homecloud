"""The page that shows a new phone its code."""

import hashlib
import json
import sqlite3
from pathlib import Path

import pytest
from fastapi.testclient import TestClient

from code_page import create_app
from store import connect, sign_out_file, sign_out_now

SERVER = "http://192.168.1.2:8788"


@pytest.fixture
def db_path(tmp_path: Path) -> Path:
    """Sign-up's database."""
    return tmp_path / "signup.db"


def test_the_code_shown_is_the_one_stored(db_path: Path) -> None:
    """The page and setup get the same code; the database holds only its hash."""
    # Arrange
    client = TestClient(create_app(db_path, "example.org"), base_url=SERVER, headers={"host": "otium.local:8788"})

    # Act
    code = client.get("/code").json()["code"]
    page = client.get("/").text

    # Assert
    assert code in page
    with sqlite3.connect(db_path) as db:
        assert db.execute("SELECT code FROM codes").fetchall() == [(hashlib.sha256(code.encode()).hexdigest(),)]


def test_a_new_page_replaces_the_old_code(db_path: Path) -> None:
    """Only the last code shown can work."""
    # Act
    codes = [TestClient(create_app(db_path, "example.org"), base_url=SERVER).get("/code").json()["code"] for _ in range(2)]

    # Assert
    assert codes[0] != codes[1]
    with sqlite3.connect(db_path) as db:
        assert db.execute("SELECT count(*) FROM codes").fetchone() == (1,)


def test_a_website_cannot_read_the_code_through_its_own_name(db_path: Path) -> None:
    """DNS rebinding: the browser reaches us, but asks for the website's name."""
    # Arrange
    client = TestClient(create_app(db_path, "example.org"), base_url=SERVER, headers={"host": "evil.example:8788"})

    # Act
    replies = [client.get(path) for path in ["/", "/code"]]

    # Assert
    assert [r.status_code for r in replies] == [403, 403]


def test_setup_learns_whether_a_phone_gets_signed_out(db_path: Path) -> None:
    """Setup warns only when there is a phone to sign out, and knows which home it found."""
    # Arrange
    client = TestClient(create_app(db_path, "example.org"), base_url=SERVER)

    # Act
    before = client.get("/code").json()
    with connect(db_path) as db:
        db.execute("INSERT INTO phones (phone, token) VALUES ('p', 't')")
    after = client.get("/code").json()

    sign_out_now(db_path)
    signed_out = client.get("/code").json()

    # Assert
    assert signed_out == before
    assert before == {"code": before["code"], "domain": "example.org", "signs_out_phone": False}
    assert after == before | {"signs_out_phone": True}


def test_the_page_names_a_service_that_failed(db_path: Path) -> None:
    """The person sees why the new phone is still waiting."""
    # Arrange
    client = TestClient(create_app(db_path, "example.org"), base_url=SERVER)
    sign_out_file(db_path).write_text("documents")

    # Act
    page = client.get("/").text

    # Assert
    assert "documents" in page


def test_what_sign_up_writes_never_runs_in_the_browser(db_path: Path) -> None:
    """Sign-up answers the internet and shares this file; a script here could ask for the recovery sheet."""
    # Arrange
    client = TestClient(create_app(db_path, "example.org"), base_url=SERVER)
    sign_out_file(db_path).write_text("<script>steal()</script>")

    # Act
    page = client.get("/").text

    # Assert
    assert "steal()" in page
    assert "<script>" not in page


def test_only_the_page_itself_can_sign_the_phone_out(db_path: Path) -> None:
    """Another website can make a browser post here, but it can't know the code."""
    # Arrange
    client = TestClient(create_app(db_path, "example.org"), base_url=SERVER)
    code = client.get("/code").json()["code"]

    # Act
    website = [client.post("/sign-out", params=params).status_code for params in ({}, {"code": "guess"})]
    asked_by_website = sign_out_file(db_path).exists()
    page = client.post("/sign-out", params={"code": code})

    # Assert
    assert (website, asked_by_website) == ([422, 403], False)
    assert "Signing out" in page.text
    assert sign_out_file(db_path).exists()


def test_a_spanish_browser_gets_the_page_in_spanish(db_path: Path) -> None:
    """The same code, in the language the person reads."""
    # Arrange
    client = TestClient(create_app(db_path, "example.org"), base_url=SERVER, headers={"accept-language": "ca,es;q=0.9,en;q=0.8"})

    # Act
    page = client.get("/").text

    # Assert
    assert "Configurar un teléfono nuevo" in page
    assert "No hay ningún teléfono conectado." in page
    assert client.get("/code").json()["code"] in page


@pytest.mark.parametrize(
    ("internet", "english", "spanish"),
    [
        ("none", "no internet", "no tiene internet"),
        ("private", "another router", "otro router"),
        ("shared", "shares your address", "comparte tu dirección"),
        ("not-ours", "set up by another home", "Otra casa configuró"),
    ],
)
def test_the_page_says_what_is_wrong_with_the_internet(
    db_path: Path, tmp_path: Path, internet: str, english: str, spanish: str
) -> None:
    """The person sees it here, because no message reaches a phone then."""
    # Arrange
    router = tmp_path / "router.json"
    client = TestClient(create_app(db_path, "example.org", router), base_url=SERVER)

    # Act
    router.write_text(json.dumps({"internet": internet}))
    pages = [client.get("/", headers={"accept-language": language}).text for language in ("en", "es")]

    # Assert
    assert english in pages[0]
    assert spanish in pages[1]


def test_the_page_says_nothing_about_an_internet_that_works(db_path: Path, tmp_path: Path) -> None:
    """Or about one it knows nothing of, behind a router that isn't ours."""
    # Arrange
    router = tmp_path / "router.json"
    client = TestClient(create_app(db_path, "example.org", router), base_url=SERVER)

    # Act
    unknown = client.get("/").text
    router.write_text(json.dumps({"internet": "public"}))
    works = client.get("/").text

    # Assert
    assert unknown == works
    assert "internet" not in works
