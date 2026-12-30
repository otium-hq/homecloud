"""Backups, on the page the power button opens (code_page.py): set one up, print the recovery sheet, or bring a home back.

The page has no rights of its own: it asks root over a socket (server/backup-door.sh), which checks the button for itself.
Answers start with "yes:" or "no:". A browser that asks for Spanish gets the page and the answer in Spanish. Every form carries the page's code, which another website can't know.
"""

import hmac
import socket
from collections.abc import Callable
from html import escape
from typing import Annotated
from urllib.parse import parse_qs

import segno
from fastapi import APIRouter, Depends, Header, HTTPException, Request
from fastapi.responses import HTMLResponse

from backup_words import ENGLISH, SPANISH, Words
from store import speaks_spanish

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

    return APIRouter(prefix="/backup", dependencies=[Depends(check_host), Depends(from_this_page)])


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
        return _show(words, words.setup, answer, code, ask, plan=plan, **{name: escape(form.get(name, "")) for name in FIELDS})

    def sheet_page(words: Words, answer: str) -> HTMLResponse:
        sheet = ask("sheet")
        if sheet.startswith("no:"):
            return setup(words, sheet, {})
        # Reason: plain text and no link, so a phone never sends the keys to a web address
        qr = segno.make(sheet, micro=False, error="m").svg_inline(scale=4)
        return _show(words, words.sheet, answer, code, ask, qr=qr, lines=_printed(sheet))

    @routes.get("")
    def start(words: Language) -> HTMLResponse:
        return setup(words, ask("status"), {})

    @routes.post("/use")
    def use(form: Form, words: Language) -> HTMLResponse:
        # Reason: a pasted key often brings a space or a line break along
        answer = ask("use s3", *("".join(form.get(name, "").split()) for name in FIELDS))
        return sheet_page(words, answer) if answer.startswith("yes:") else setup(words, answer, form)

    @routes.post("/use-drive")
    def use_drive(words: Language) -> HTMLResponse:
        answer = ask("use drive")
        return sheet_page(words, answer) if answer.startswith("yes:") else setup(words, answer, {})

    @routes.post("/sheet")
    def sheet(words: Language) -> HTMLResponse:
        return sheet_page(words, "")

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
