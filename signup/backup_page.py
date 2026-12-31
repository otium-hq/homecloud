"""Backups: set one up, keep the recovery sheet, or bring a home back.

The owner gets here with the home's password at openclaw.<domain>/backup, or with the power button (code_page.py), the only way on a
server with no home yet. The page asks root over a socket (server/backup-door.sh); answers start with "yes:" or "no:". A browser that
asks for Spanish gets the page and the answer in Spanish. At the power button every form carries the page's code, which another website can't know.
"""

import hmac
import socket
from base64 import b64encode
from collections.abc import Callable
from html import escape
from typing import Annotated
from urllib.parse import parse_qs

import segno
from fastapi import APIRouter, Cookie, Depends, Header, HTTPException, Request
from fastapi.responses import HTMLResponse, RedirectResponse, Response

from backup_words import ENGLISH, SPANISH, Words
from sign_in import SignIn, Spanish
from store import speaks_spanish

PATH = "/backup"
SIGN_IN = f"{PATH}/sign-in"
DOOR = "/run/backup-door/page"
FIELDS = ("endpoint", "bucket", "key_id", "secret")


def ask_root(*lines: str) -> str:
    """Send one request to the door and return its answer."""
    with socket.socket(socket.AF_UNIX) as door:
        door.settimeout(310)
        door.connect(DOOR)
        door.sendall("\n".join(lines).encode())
        door.shutdown(socket.SHUT_WR)
        # Reason: only the end, an empty first line means something in "plan"
        return b"".join(iter(lambda: door.recv(4096), b"")).decode().rstrip()


def _message(answer: str, words: Words, ask: Callable[..., str]) -> str:
    text = answer.partition(": ")[2] or answer
    if text and words is SPANISH:
        text = ask("spanish", text)
    return escape(text[:1].upper() + text[1:])


def _printed(sheet: str) -> str:
    # Reason: a person may have to type it, and four at a time is what people manage
    lines = []
    for line in sheet.splitlines():
        name, _, value = line.partition("=")
        if name != "RESTIC_REPOSITORY":
            value = " ".join(value[i : i + 4] for i in range(0, len(value), 4))
        lines.append(f"<code>{name}={escape(value)}</code>")
    return "<br>".join(lines)


async def _form(request: Request) -> dict[str, str]:
    return {name: values[0] for name, values in parse_qs((await request.body()).decode()).items()}


def _language(accept_language: Annotated[str, Header()] = "en") -> Words:
    return SPANISH if speaks_spanish(accept_language) else ENGLISH


Form = Annotated[dict[str, str], Depends(_form)]
Language = Annotated[Words, Depends(_language)]


def _router(code: str, check_host: Callable[[Request], None]) -> APIRouter:
    def from_this_page(request: Request, form: Form) -> None:
        if request.method == "POST" and not hmac.compare_digest(form.get("code", "").encode(), code.encode()):
            raise HTTPException(403)

    return APIRouter(prefix=PATH, dependencies=[Depends(check_host), Depends(from_this_page)])


def _show(words: Words, page: str, answer: str, code: str, ask: Callable[..., str], **fields: str) -> HTMLResponse:
    token = f'<input type="hidden" name="code" value="{code}">'
    # Reason: a browser must not keep a page with keys on it
    return HTMLResponse(words.head + page.format(message=_message(answer, words, ask), token=token, **fields), headers={"cache-control": "no-store"})


def setup_routes(code: str, check_host: Callable[[Request], None], ask: Callable[..., str] = ask_root) -> APIRouter:
    """For a server with a home: choose where its backup goes, and see the recovery sheet."""
    routes = _router(code, check_host)

    def setup(words: Words, answer: str, form: dict[str, str]) -> HTMLResponse:
        place, *proposed = ask("plan").splitlines() or [""]
        plan = words.now.format(words.usb_drive if place.startswith("/") else escape(place)) if place else ""
        if proposed:
            plan += words.proposed.format(*map(escape, proposed))
            form = dict(zip(FIELDS, proposed, strict=False)) | form
        other = "open" if form.get("endpoint") else ""
        typed = {name: escape(form.get(name, "")) for name in ("master_id", *FIELDS)}
        return _show(words, words.setup, answer, code, ask, plan=plan, other=other, **typed)

    def sheet_page(words: Words, answer: str) -> HTMLResponse:
        sheet = ask("sheet")
        if sheet.startswith("no:"):
            return setup(words, sheet, {})
        # Reason: plain text and no link, so a phone never sends the keys to a web address
        qr = segno.make(sheet, micro=False, error="m").svg_inline(scale=4)
        paper = words.paper.format(qr=qr, lines=_printed(sheet))
        # Reason: it's in the page already, so keeping it needs no second visit
        file = b64encode((words.head + paper).encode()).decode()
        return _show(words, words.sheet, answer, code, ask, paper=paper, file=file)

    @routes.get("")
    def start(words: Language) -> HTMLResponse:
        return setup(words, ask("status"), {})

    # Reason: a pasted key often brings a space or a line break along
    def pasted(form: dict[str, str], *names: str) -> list[str]:
        return ["".join(form.get(name, "").split()) for name in names]

    @routes.post("/backblaze")
    def use_backblaze(form: Form, words: Language) -> HTMLResponse:
        answer = ask("use backblaze", *pasted(form, "master_id", "master_key"))
        return sheet_page(words, answer) if answer.startswith("yes:") else setup(words, answer, form)

    @routes.post("/use")
    def use(form: Form, words: Language) -> HTMLResponse:
        answer = ask("use s3", *pasted(form, *FIELDS))
        return sheet_page(words, answer) if answer.startswith("yes:") else setup(words, answer, form)

    @routes.post("/use-drive")
    def use_drive(words: Language) -> HTMLResponse:
        answer = ask("use drive")
        return sheet_page(words, answer) if answer.startswith("yes:") else setup(words, answer, {})

    @routes.post("/sheet")
    def sheet(words: Language) -> HTMLResponse:
        return sheet_page(words, "")

    return routes


def owner_routes(owner: SignIn, ask: Callable[..., str] = ask_root) -> APIRouter:
    """The same page at openclaw.<domain>, for a phone that knows the home's password."""
    Home = Annotated[str, Cookie()]

    def only_the_owner(home: Home = "") -> None:
        if not owner.done(home):
            raise HTTPException(303, headers={"location": SIGN_IN})

    # Reason: no code in these forms. Another website's doesn't bring the cookie along (sign_in.py)
    routes = APIRouter()
    routes.include_router(setup_routes("", only_the_owner, ask))

    @routes.get(SIGN_IN)
    def sign_in(spanish: Spanish, words: Language, home: Home = "") -> Response:
        return RedirectResponse(PATH) if owner.done(home) else owner.ask(words.title, spanish)

    @routes.post(SIGN_IN)
    async def check(request: Request, spanish: Spanish, words: Language) -> Response:
        return await owner.check(request, words.title, spanish)

    return routes


def restore_routes(code: str, check_host: Callable[[Request], None], ask: Callable[..., str] = ask_root) -> APIRouter:
    """For a server with no home yet: bring one back from its sheet."""
    routes = _router(code, check_host)

    @routes.get("")
    def start(words: Language) -> HTMLResponse:
        answer = ask("status")
        if "stopped halfway" in answer:
            return _show(words, words.restore, answer, code, ask, sheet="")
        if "coming back" in answer:
            return _show(words, words.restoring, answer, code, ask)
        if "no backup is set up" not in answer:
            return _show(words, words.restoring, "yes: your home is back. Its apps are starting.", code, ask)
        return _show(words, words.restore, "", code, ask, sheet="")

    @routes.post("/restore")
    def restore(form: Form, words: Language) -> HTMLResponse:
        sheet = form.get("sheet", "")
        answer = ask("restore", *("".join(line.split()) for line in sheet.splitlines()))
        if answer.startswith("yes:"):
            return _show(words, words.restoring, answer, code, ask)
        return _show(words, words.restore, answer, code, ask, sheet=escape(sheet))

    return routes
