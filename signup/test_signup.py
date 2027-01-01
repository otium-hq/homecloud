"""The sign-up contract the phone depends on."""

import json
from concurrent.futures import ThreadPoolExecutor
from contextlib import closing
from pathlib import Path

import pytest
from fastapi.testclient import TestClient

from signup import create_app
from store import CODE_SECONDS, all_signed_out, connect, new_code, new_phone_file, sign_out_file, sign_out_now

TOKEN = "t" * 32
PHONE = "p" * 32
OTHER_PHONE = "o" * 32
NTFY = {"ntfy_url": "https://ntfy.example.org", "ntfy_password": "secret"}
CHAT = {"chat_password": "secret"}


def home(folder: Path, sign_ins: dict[str, dict[str, str]], passwords_differ: bool = False, chat_ready: bool = True) -> TestClient:
    """Start sign-up on a home with these services; the same folder is the same home."""
    settings = folder / "settings.json"
    settings.write_text(json.dumps({"token": TOKEN, "sign_ins": sign_ins, "passwords_differ": passwords_differ, "chat_ready": chat_ready}))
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


def enrol(client: TestClient, token: str, phone: str) -> tuple[int, dict[str, str]]:
    """Ask to join, as a phone does."""
    reply = client.post("/enrol", json={"token": token, "phone_key": phone})
    return reply.status_code, reply.json()


def test_a_new_phone_gets_nothing_until_the_old_one_is_signed_out(tmp_path: Path) -> None:
    """The old passwords are never handed to the new phone, and the old phone is out for good."""
    # Arrange
    client = home(tmp_path, {"ntfy": NTFY})
    enrol(client, TOKEN, PHONE)
    code = new_code(tmp_path / "signup.db")
    request = sign_out_file(tmp_path / "signup.db")

    # Act
    waiting = enrol(client, code, OTHER_PHONE)
    request.write_text("documents")
    failing = enrol(client, code, OTHER_PHONE)
    request.write_text("documents, health")
    in_spanish = client.post(
        "/enrol", json={"token": code, "phone_key": OTHER_PHONE}, headers={"accept-language": "es-MX,es;q=0.9"}
    ).json()["detail"]
    request.unlink()  # server/sign-out.nix is done
    joined = enrol(client, code, OTHER_PHONE)

    # Assert
    assert (waiting[0], failing[0]) == (503, 503)
    assert "documents" in failing[1]["detail"]
    assert "documentos, salud" in in_spanish
    assert joined == (200, NTFY)
    assert enrol(client, TOKEN, PHONE)[0] == 409


def test_a_home_with_different_passwords_makes_one_before_its_first_phone_gets_any(tmp_path: Path) -> None:
    """Nobody is signed in, but the owner must end up with one password for everything."""
    # Arrange
    client = home(tmp_path, {"chat": CHAT}, passwords_differ=True)

    # Act
    waiting = enrol(client, TOKEN, PHONE)
    sign_out_file(tmp_path / "signup.db").unlink()  # server/sign-out.nix is done
    joined = enrol(home(tmp_path, {"chat": CHAT}), TOKEN, PHONE)

    # Assert
    assert waiting == (503, {"detail": "Getting your sign-ins ready. This can take a minute."})  # no word of an old phone
    assert joined == (200, CHAT)


def test_the_first_phone_waits_for_the_chats_keys(tmp_path: Path) -> None:
    waiting = home(tmp_path, {"ntfy": {"ntfy_user": "phone"}}, chat_ready=False)

    early = enrol(waiting, TOKEN, PHONE)
    later = enrol(home(tmp_path, {"ntfy": {"ntfy_user": "phone"}}), TOKEN, PHONE)

    assert early == (503, {"detail": "Getting your sign-ins ready. This can take a minute."})
    assert later == (200, {"ntfy_user": "phone"})


def test_a_code_works_once_and_not_for_long(tmp_path: Path) -> None:
    """A used, an expired and a replaced code let nobody else in, and sign nobody out."""
    # Arrange
    db_path = tmp_path / "signup.db"
    client = home(tmp_path, {"ntfy": NTFY})
    enrol(client, TOKEN, PHONE)
    replaced, expired = new_code(db_path), new_code(db_path)
    with connect(db_path) as db:
        db.execute("UPDATE codes SET made_at = made_at - ?", (CODE_SECONDS + 1,))

    # Act
    refused = [enrol(client, code, OTHER_PHONE)[0] for code in (replaced, expired)]
    still_in = enrol(client, TOKEN, PHONE)
    code = new_code(db_path)
    used = [enrol(client, code, phone)[0] for phone in (OTHER_PHONE, "z" * 32)]

    # Assert
    assert (refused, still_in) == ([403, 403], (200, NTFY))
    assert used == [503, 409]


def test_the_homes_own_token_works_until_a_phone_has_signed_up(tmp_path: Path) -> None:
    """A press of the button before the first setup doesn't break it; after a phone is in, a lost box is no way in."""
    # Arrange
    pressed, coded = tmp_path / "pressed", tmp_path / "coded"
    pressed.mkdir()
    coded.mkdir()
    code = new_code(coded / "signup.db")
    new_code(pressed / "signup.db")

    # Act
    first = enrol(home(pressed, {"ntfy": NTFY}), TOKEN, PHONE)
    by_code = enrol(home(coded, {"ntfy": NTFY}), code, PHONE)
    lost_box = enrol(home(coded, {"ntfy": NTFY}), TOKEN, OTHER_PHONE)

    # Assert
    assert (first, by_code) == ((200, NTFY), (200, NTFY))
    assert lost_box[0] == 403


def test_sign_out_now_shuts_the_phone_out_before_there_is_a_new_one(tmp_path: Path) -> None:
    """A lost phone is out at once; the next one is let in without another round of new passwords."""
    # Arrange
    db_path = tmp_path / "signup.db"
    client = home(tmp_path, {"ntfy": NTFY})
    enrol(client, TOKEN, PHONE)

    # Act
    sign_out_now(db_path)
    asked = sign_out_file(db_path).exists()
    lost = enrol(client, TOKEN, PHONE)
    sign_out_file(db_path).unlink()  # server/sign-out.nix is done
    replacement = enrol(client, new_code(db_path), OTHER_PHONE)

    # Assert
    assert asked
    assert lost[0] == 409
    assert replacement == (200, NTFY)


def test_sign_out_now_cancels_a_token_lost_in_the_post(tmp_path: Path) -> None:
    """Nobody has signed up yet, and the box went missing."""
    # Arrange
    client = home(tmp_path, {"ntfy": NTFY})

    # Act
    sign_out_now(tmp_path / "signup.db")

    # Assert
    assert enrol(client, TOKEN, PHONE)[0] == 403


def test_an_emptied_database_does_not_look_like_a_signed_out_phone(tmp_path: Path) -> None:
    """Or a home that undoes a release which lost the database would sign its owner out."""
    db_path = tmp_path / "signup.db"
    with closing(connect(db_path)) as db:
        assert not all_signed_out(db)

        sign_out_now(db_path)
        assert all_signed_out(db)

        db.execute("INSERT INTO phones VALUES ('new phone', 'its code', 0)")
        assert not all_signed_out(db)


def test_the_home_hears_of_a_new_phone_when_it_signs_up_and_when_its_done(tmp_path: Path) -> None:
    """So it can hand over the owner's waiting chat keys (server/owner-keys.nix). A stranger can't make it."""
    # Arrange
    client, new_phone = home(tmp_path, {"ntfy": NTFY}), new_phone_file(tmp_path / "signup.db")
    heard = []

    # Act
    for path, body in [
        ("/enrol", {"token": "wrong" * 8, "phone_key": OTHER_PHONE}),
        ("/enrol", {"token": TOKEN, "phone_key": PHONE}),
        ("/done", {"phone_key": OTHER_PHONE}),
        ("/done", {"phone_key": PHONE}),
    ]:
        client.post(path, json=body)
        heard.append(new_phone.exists())
        new_phone.unlink(missing_ok=True)  # server/owner-keys.nix has it

    # Assert
    assert heard == [False, True, False, True]


def test_the_home_speaks_the_newest_phones_language(tmp_path: Path) -> None:
    """Spanish or English, as the phone says; a phone that's refused changes nothing."""
    # Arrange
    client = home(tmp_path, {"ntfy": NTFY})
    language = tmp_path / "language"

    def ask(token: str, phone: str, speaks: str) -> tuple[int, str]:
        reply = client.post("/enrol", json={"token": token, "phone_key": phone}, headers={"accept-language": speaks})
        return reply.status_code, reply.json().get("detail", "")

    # Act
    joined = ask(TOKEN, PHONE, "es-US")
    refused = ask("wrong" * 8, OTHER_PHONE, "en-US")

    # Assert
    assert joined == (200, "")
    assert language.read_text() == "es"
    assert refused == (403, "That code isn't right, or it's too old. Get a new one and try again.")
    assert ask("wrong" * 8, OTHER_PHONE, "es-US")[1].startswith("Ese código no es correcto")
    waiting = ask(new_code(tmp_path / "signup.db"), OTHER_PHONE, "fr-FR")
    assert waiting == (503, "Getting your sign-ins ready. This can take a minute.")
    assert language.read_text() == "en"
