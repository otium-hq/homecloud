"""Sign-up's shared state: phones, codes, and the sign-out of an old phone.

store.py new-code DB prints a code for a new phone; store.py sign-out DB signs the phone out now.
store.py all-signed-out DB exits 0 if every phone there ever was is signed out, for the updater (server/update.sh).
"""

import hashlib
import os
import re
import secrets
import sqlite3
import sys
import time
from contextlib import closing
from pathlib import Path

CODE_SECONDS = 600
SPANISH_APPS = {
    "Mercury's browser": "el navegador de Mercury",
    "notifications": "notificaciones",
    "chat": "chat",
    "documents": "documentos",
    "calendar": "calendario",
    "health": "salud",
    "photos": "fotos",
    "vault": "caja fuerte",
}


def connect(db_path: Path) -> sqlite3.Connection:
    """Open sign-up's database, made on first use."""
    db = sqlite3.connect(db_path)
    # Reason: UNIQUE lets exactly one phone claim a token
    db.execute(
        "CREATE TABLE IF NOT EXISTS phones "
        "(phone TEXT PRIMARY KEY, token TEXT NOT NULL UNIQUE, signed_out INTEGER NOT NULL DEFAULT 0)"
    )
    db.execute(
        "CREATE TABLE IF NOT EXISTS deliveries "
        "(phone TEXT NOT NULL, service TEXT NOT NULL, closed INTEGER NOT NULL DEFAULT 0, PRIMARY KEY (phone, service))"
    )
    db.execute("CREATE TABLE IF NOT EXISTS codes (code TEXT PRIMARY KEY, made_at INTEGER NOT NULL)")
    return db


def hash_secret(secret: str) -> str:
    """What the database keeps instead of a token or a phone's key."""
    return hashlib.sha256(secret.encode()).hexdigest()


def new_code(db_path: Path) -> str:
    """Make the code for a new phone. The last one stops working."""
    code = secrets.token_urlsafe(24)
    with closing(connect(db_path)) as db, db:
        db.execute("DELETE FROM codes")
        db.execute("INSERT INTO codes VALUES (?, ?)", (hash_secret(code), int(time.time())))
    return code


def sign_out_file(db_path: Path) -> Path:
    """Here while the old phone is being signed out (server/sign-out.nix). Holds the services that failed, if any."""
    return db_path.with_name("sign-out")


def new_phone_file(db_path: Path) -> Path:
    """Here when a phone has signed up, and again when it's done, until the home has seen it (server/owner-keys.nix)."""
    return db_path.with_name("new-phone")


def sign_out_phones(db: sqlite3.Connection, db_path: Path) -> None:
    """Refuse every phone from now on, and ask the server to change every password; systemd watches for the file."""
    db.execute("UPDATE phones SET signed_out = 1")
    sign_out_file(db_path).touch()
    # Reason: it must outlive a power cut, or the old phone would stay signed in
    folder = os.open(db_path.parent, os.O_RDONLY)
    os.fsync(folder)
    os.close(folder)


def phone_signed_in(db: sqlite3.Connection) -> bool:
    """Whether a new phone would sign one out."""
    return db.execute("SELECT 1 FROM phones WHERE NOT signed_out").fetchone() is not None


def all_signed_out(db: sqlite3.Connection) -> bool:
    """Whether someone signed the last phone out. False if there never was one, so an emptied database doesn't count."""
    return db.execute("SELECT MIN(signed_out) FROM phones").fetchone() == (1,)


def sign_out_now(db_path: Path) -> None:
    """Sign the phone out before there's a new one; before the first setup, cancel the token the home shipped with."""
    with closing(connect(db_path)) as db, db:
        db.execute("BEGIN IMMEDIATE")
        sign_out_phones(db, db_path)
        # Reason: the shipped token works only while the table is empty
        db.execute("INSERT OR IGNORE INTO phones VALUES ('nobody', 'nothing', 1)")


def speaks_spanish(accept_language: str) -> bool:
    """Whether an Accept-Language header, which lists its languages best first, has Spanish before English."""
    return re.findall(r"\b(?:en|es)\b", accept_language.lower())[:1] == ["es"]


def language_file(db_path: Path) -> Path:
    """What the owner's newest phone speaks, "en" or "es". The server's own messages read it too (server/matrix-account.sh)."""
    return db_path.with_name("language")


def sign_out_status(db_path: Path, working: str, spanish: bool = False) -> str | None:
    """What to tell a person while a sign-out runs: working, or what still fails. None when it's done."""
    try:
        failed = sign_out_file(db_path).read_text()
    except FileNotFoundError:
        return None
    if failed and spanish:
        apps = ", ".join(SPANISH_APPS.get(app, app) for app in failed.strip().split(", "))
        return f"Tu teléfono anterior todavía tiene acceso a: {apps}. Seguimos intentando desconectarlo."
    if failed:
        return f"Your old phone is still signed in to {failed}. We keep trying to sign it out."
    return working


if __name__ == "__main__":
    command, db_file = sys.argv[1:]
    if command == "new-code":
        print(new_code(Path(db_file)))
    elif command == "sign-out":
        sign_out_now(Path(db_file))
    elif command == "all-signed-out":
        with closing(connect(Path(db_file))) as phones:
            sys.exit(not all_signed_out(phones))
    else:
        sys.exit(f"unknown command: {command}")
