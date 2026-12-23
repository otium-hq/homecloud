"""The page that shows a new phone its code."""

import hashlib
import sqlite3
from pathlib import Path

import pytest
from fastapi.testclient import TestClient

from code_page import create_app

SERVER = "http://192.168.1.2:8788"


@pytest.fixture
def db_path(tmp_path: Path) -> Path:
    """Sign-up's database."""
    return tmp_path / "signup.db"


def test_the_code_shown_is_the_one_stored(db_path: Path) -> None:
    """The page and setup get the same code; the database holds only its hash."""
    # Arrange
    client = TestClient(create_app(db_path), base_url=SERVER, headers={"host": "otium.local:8788"})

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
    codes = [TestClient(create_app(db_path), base_url=SERVER).get("/code").json()["code"] for _ in range(2)]

    # Assert
    assert codes[0] != codes[1]
    with sqlite3.connect(db_path) as db:
        assert db.execute("SELECT count(*) FROM codes").fetchone() == (1,)


def test_a_website_cannot_read_the_code_through_its_own_name(db_path: Path) -> None:
    """DNS rebinding: the browser reaches us, but asks for the website's name."""
    # Arrange
    client = TestClient(create_app(db_path), base_url=SERVER, headers={"host": "evil.example:8788"})

    # Act
    replies = [client.get(path) for path in ["/", "/code"]]

    # Assert
    assert [r.status_code for r in replies] == [403, 403]
