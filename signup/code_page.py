"""The code for a new phone, shown on the home's own network for a few minutes after a press of the power button.

GET / -> a page for a person. GET /code -> {"code", "domain", "signs_out_phone"} for setup, which reads it by itself.
Each start makes a new code and drops the last one. POST /sign-out?code= -> signs a lost phone out now.
Runs as its own process, so nothing answers outside that window. The unit limits who can connect.
"""

import hmac
import sys
from contextlib import closing
from pathlib import Path
from typing import Annotated

import uvicorn
from fastapi import FastAPI, HTTPException, Query, Request
from fastapi.responses import HTMLResponse, RedirectResponse

from store import connect, new_code, phone_signed_in, sign_out_now, sign_out_status

NAME = "otium.local"
PAGE = """<!doctype html><meta name="viewport" content="width=device-width"><title>New phone</title>
<h1>Set up a new phone</h1>
<p><strong>{status}</strong></p>
<details><summary>Show the code</summary><p><code>{code}</code></p></details>
<details><summary>My phone is lost</summary>
<p>It loses access to everything in your home. You can set up a new phone any time.</p>
<form method="post" action="/sign-out?code={code}"><button>Sign it out now</button></form></details>"""


def _check_host(request: Request) -> None:
    # Reason: a website open on a home device can point its own name here, and then read what we answer
    if request.url.hostname not in (NAME, request.scope["server"][0]):
        raise HTTPException(403)


def create_app(db_path: Path, domain: str) -> FastAPI:
    """Make a new code and build the app that shows it."""
    code = new_code(db_path)
    app = FastAPI(openapi_url=None)

    @app.get("/", response_class=HTMLResponse)
    def page(request: Request) -> str:
        _check_host(request)
        with closing(connect(db_path)) as db:
            idle = "This signs out your current phone." if phone_signed_in(db) else "No phone is signed in."
        return PAGE.format(status=sign_out_status(db_path) or idle, code=code)

    @app.get("/code")
    def for_setup(request: Request) -> dict[str, str | bool]:
        _check_host(request)
        with closing(connect(db_path)) as db:
            return {"code": code, "domain": domain, "signs_out_phone": phone_signed_in(db)}

    @app.post("/sign-out")
    def sign_out(request: Request, code_shown: Annotated[str, Query(alias="code")]) -> RedirectResponse:
        _check_host(request)
        # Reason: any website can make a browser post here, but only this page knows the code
        if not hmac.compare_digest(code_shown.encode(), code.encode()):
            raise HTTPException(403)
        sign_out_now(db_path)
        return RedirectResponse("/", status_code=303)

    return app


if __name__ == "__main__":
    db_file, domain, port = sys.argv[1:]
    # Reason: IPv4 only; over IPv6 a home device can have a public address, so "from the home" is hard to tell
    uvicorn.run(create_app(Path(db_file), domain), host="0.0.0.0", port=int(port), access_log=False)  # noqa: S104
