"""Phone sign-up: a phone with a one-time token gets its sign-ins for every service. The first one uses the token its
home shipped with; a later one uses a code (store.py), which signs the old phone out.

POST /enrol {token, phone_key} -> 200 with every sign-in still open for that phone ({} if none), 403 wrong or expired
token, 409 token used by another phone or a phone that was signed out, 503 while the old phone is being signed out.
POST /done {phone_key} -> 204. Closes the sign-ins that phone was given; nobody can fetch those again.
phone_key is a random secret the phone saves before its first call and keeps for good. A lost reply can be asked for
again, and a service added later reaches a phone that signed up long ago.
"""

import hmac
import sqlite3
import sys
import time
from contextlib import closing
from pathlib import Path
from typing import Annotated

import uvicorn
from fastapi import FastAPI, HTTPException
from pydantic import BaseModel, StringConstraints

from store import CODE_SECONDS, connect, hash_secret, phone_signed_in, sign_out_phones, sign_out_status

Secret = Annotated[str, StringConstraints(min_length=32, max_length=256)]


class Settings(BaseModel):
    """What the home hands this service at start."""

    token: Secret
    sign_ins: dict[str, dict[str, str]]  # per service, the fields its reply carries
    passwords_differ: bool = False  # the apps don't all have the home's one password yet


class EnrolRequest(BaseModel):
    """A phone asking to join."""

    token: Secret
    phone_key: Secret


class DoneRequest(BaseModel):
    """A phone that has saved its sign-ins."""

    phone_key: Secret


def _claim(db: sqlite3.Connection, db_path: Path, settings: Settings, token: str, phone: str) -> None:
    """Let a new phone in on a token nobody has used, and sign the old one out."""
    home_token = hash_secret(settings.token)
    if db.execute("SELECT 1 FROM phones WHERE token = ?", (token,)).fetchone():
        raise HTTPException(409, "This code has already been used to set up a phone.")
    good = [code for (code,) in db.execute("SELECT code FROM codes WHERE made_at > ?", (time.time() - CODE_SECONDS,))]
    # Reason: once a phone is in, a box lost on its way here must not let anyone else in
    if db.execute("SELECT 1 FROM phones").fetchone() is None:
        good.append(home_token)
    if not any(hmac.compare_digest(token, one) for one in good):
        raise HTTPException(403, "That code isn't right, or it's too old. Get a new one and try again.")
    # Reason: signing out gives every app the same new password, so no new phone ever holds a mix
    if phone_signed_in(db) or settings.passwords_differ:
        sign_out_phones(db, db_path)
    db.execute("INSERT INTO phones (phone, token) VALUES (?, ?)", (phone, token))


def create_app(settings_path: Path, db_path: Path) -> FastAPI:
    """Build the app from its settings file and its database."""
    settings = Settings.model_validate_json(settings_path.read_text())
    app = FastAPI(openapi_url=None)

    @app.post("/enrol")
    def enrol(request: EnrolRequest) -> dict[str, str]:
        phone = hash_secret(request.phone_key)
        with closing(connect(db_path)) as db, db:
            db.execute("BEGIN IMMEDIATE")  # one phone at a time
            known = db.execute("SELECT signed_out FROM phones WHERE phone = ?", (phone,)).fetchone()
            # Reason: a phone that signed up stays in on its key alone, whatever happens to tokens later
            if known is None:
                _claim(db, db_path, settings, hash_secret(request.token), phone)
            elif known == (1,):
                raise HTTPException(409, "This phone was signed out. Get a new code to set it up again.")
            signing_out = sign_out_status(db_path, "Getting your sign-ins ready. This can take a minute.")
            closed = {
                service
                for (service,) in db.execute("SELECT service FROM deliveries WHERE phone = ? AND closed", (phone,))
            }
            waiting = {service: fields for service, fields in settings.sign_ins.items() if service not in closed}
            if signing_out is None:
                db.executemany(
                    "INSERT OR IGNORE INTO deliveries (phone, service) VALUES (?, ?)",
                    [(phone, service) for service in waiting],
                )
        # Reason: raised out here, so the phone's claim is kept
        if signing_out is not None:
            raise HTTPException(503, signing_out)
        return {name: value for fields in waiting.values() for name, value in fields.items()}

    @app.post("/done", status_code=204)
    def done(request: DoneRequest) -> None:
        with closing(connect(db_path)) as db, db:
            db.execute("UPDATE deliveries SET closed = 1 WHERE phone = ?", (hash_secret(request.phone_key),))

    return app


if __name__ == "__main__":
    settings_file, db_file, port = sys.argv[1:]
    uvicorn.run(create_app(Path(settings_file), Path(db_file)), host="127.0.0.1", port=int(port), access_log=False)
