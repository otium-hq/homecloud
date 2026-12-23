"""Phone sign-up: the first phone with the home's one-time token gets its sign-ins for every service.

POST /enrol {token, phone_key} -> 200 with every sign-in still open for that phone ({} if none), 403 wrong token,
409 token already used by another phone.
POST /done {phone_key} -> 204. Closes the sign-ins that phone was given; nobody can fetch those again.
phone_key is a random secret the phone saves before its first call and keeps for good. A lost reply can be asked for
again, and a service added later reaches a phone that signed up long ago.
"""

import hashlib
import hmac
import sqlite3
import sys
from contextlib import closing
from pathlib import Path
from typing import Annotated

import uvicorn
from fastapi import FastAPI, HTTPException
from pydantic import BaseModel, StringConstraints

Secret = Annotated[str, StringConstraints(min_length=32, max_length=256)]


class Settings(BaseModel):
    """What the home hands this service at start."""

    token: Secret
    sign_ins: dict[str, dict[str, str]]  # per service, the fields its reply carries


class EnrolRequest(BaseModel):
    """A phone asking to join."""

    token: Secret
    phone_key: Secret


class DoneRequest(BaseModel):
    """A phone that has saved its sign-ins."""

    phone_key: Secret


def _hash(secret: str) -> str:
    return hashlib.sha256(secret.encode()).hexdigest()


def create_app(settings_path: Path, db_path: Path) -> FastAPI:
    """Build the app from its settings file and its database, made on first use."""
    settings = Settings.model_validate_json(settings_path.read_text())
    with closing(sqlite3.connect(db_path)) as db, db:
        # Reason: UNIQUE lets exactly one phone claim a token, however many ask at once
        db.execute("CREATE TABLE IF NOT EXISTS phones (phone TEXT PRIMARY KEY, token TEXT NOT NULL UNIQUE)")
        db.execute(
            "CREATE TABLE IF NOT EXISTS deliveries "
            "(phone TEXT NOT NULL, service TEXT NOT NULL, closed INTEGER NOT NULL DEFAULT 0, "
            "PRIMARY KEY (phone, service))"
        )
    app = FastAPI(openapi_url=None)

    @app.post("/enrol")
    def enrol(request: EnrolRequest) -> dict[str, str]:
        token, phone = _hash(request.token), _hash(request.phone_key)
        with closing(sqlite3.connect(db_path)) as db, db:
            known = "SELECT 1 FROM phones WHERE phone = ?"
            # Reason: a phone that signed up stays in on its key alone, whatever happens to tokens later
            if not db.execute(known, (phone,)).fetchone():
                if not hmac.compare_digest(token, _hash(settings.token)):
                    raise HTTPException(403, "That code isn't right. Check it and try again.")
                db.execute("INSERT OR IGNORE INTO phones (phone, token) VALUES (?, ?)", (phone, token))
                if not db.execute(known, (phone,)).fetchone():
                    raise HTTPException(409, "This code has already been used to set up a phone.")
            closed = {
                service
                for (service,) in db.execute("SELECT service FROM deliveries WHERE phone = ? AND closed", (phone,))
            }
            waiting = {service: fields for service, fields in settings.sign_ins.items() if service not in closed}
            db.executemany(
                "INSERT OR IGNORE INTO deliveries (phone, service) VALUES (?, ?)",
                [(phone, service) for service in waiting],
            )
        return {name: value for fields in waiting.values() for name, value in fields.items()}

    @app.post("/done", status_code=204)
    def done(request: DoneRequest) -> None:
        with closing(sqlite3.connect(db_path)) as db, db:
            db.execute("UPDATE deliveries SET closed = 1 WHERE phone = ?", (_hash(request.phone_key),))

    return app


if __name__ == "__main__":
    settings_file, db_file, port = sys.argv[1:]
    uvicorn.run(create_app(Path(settings_file), Path(db_file)), host="127.0.0.1", port=int(port), access_log=False)
