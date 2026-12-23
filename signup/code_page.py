"""The code for a new phone, shown on the home's own network for a few minutes after a press of the power button.

GET / -> a page for a person. GET /code -> {"code"} for setup. Each start makes a new code and drops the last one.
Runs as its own process, so nothing answers outside that window. The unit limits who can connect.
"""

import hashlib
import secrets
import sqlite3
import sys
import time
from contextlib import closing
from pathlib import Path

import uvicorn
from fastapi import FastAPI, HTTPException, Request
from fastapi.responses import HTMLResponse

ALPHABET = "23456789ABCDEFGHJKMNPQRSTUVWXYZ"  # no 0/O or 1/I/L
CODE_LENGTH = 8
NAME = "otium.local"
PAGE = """<!doctype html><meta name="viewport" content="width=device-width"><title>New phone</title>
<h1>Set up a new phone</h1>
<p><strong>This signs out your current phone.</strong></p>
<details><summary>Show the code</summary><p style="font-size:3em">{code}</p></details>"""


def _check_host(request: Request) -> None:
    # Reason: a website open on a home device can point its own name here, and then read what we answer
    if request.url.hostname not in (NAME, request.scope["server"][0]):
        raise HTTPException(403)


def create_app(db_path: Path) -> FastAPI:
    """Make a new code, store its hash for sign-up, and build the app that shows it."""
    code = "".join(secrets.choice(ALPHABET) for _ in range(CODE_LENGTH))
    with closing(sqlite3.connect(db_path)) as db, db:
        db.execute("CREATE TABLE IF NOT EXISTS codes (code TEXT PRIMARY KEY, made_at INTEGER NOT NULL)")
        db.execute("DELETE FROM codes")
        db.execute("INSERT INTO codes VALUES (?, ?)", (hashlib.sha256(code.encode()).hexdigest(), int(time.time())))
    app = FastAPI(openapi_url=None)

    @app.get("/", response_class=HTMLResponse)
    def page(request: Request) -> str:
        _check_host(request)
        return PAGE.format(code=code)

    @app.get("/code")
    def for_setup(request: Request) -> dict[str, str]:
        _check_host(request)
        return {"code": code}

    return app


if __name__ == "__main__":
    db_file, port = sys.argv[1:]
    # Reason: IPv4 only; over IPv6 a home device can have a public address, so "from the home" is hard to tell
    uvicorn.run(create_app(Path(db_file)), host="0.0.0.0", port=int(port), access_log=False)  # noqa: S104
