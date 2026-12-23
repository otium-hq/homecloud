"""Backups, on the page the power button opens (code_page.py): set one up, print the recovery sheet, or bring a home back.

The page has no rights of its own: it asks root over a socket (server/backup-door.sh), which checks the button for itself.
Answers start with "yes:" or "no:". Every form carries the page's code, which another website can't know.
"""

import hmac
import socket
from collections.abc import Callable
from html import escape
from typing import Annotated
from urllib.parse import parse_qs

import segno
from fastapi import APIRouter, Depends, HTTPException, Request
from fastapi.responses import HTMLResponse

DOOR = "/run/backup-door/page"
FIELDS = ("endpoint", "bucket", "key_id", "secret")
HEAD = """<!doctype html><meta name="viewport" content="width=device-width"><title>Backup</title>
<style>label{display:block;margin:.5em 0}input,textarea{width:100%;max-width:30em}code{word-break:break-word}
@media print{.screen{display:none}}</style>"""
SETUP = """<h1>Backup</h1><p><strong>{message}</strong></p>
<p>Your home is copied every hour, encrypted before it leaves this server.</p>
{plan}
<h2>To a storage service</h2>
<p>Make a key there that can open this one bucket and nothing else.</p>
<form method="post" action="/backup/use">{token}
<label>Address <input name="endpoint" value="{endpoint}" placeholder="s3.example.com" required></label>
<label>Bucket <input name="bucket" value="{bucket}" required></label>
<label>Key ID <input name="key_id" value="{key_id}" autocomplete="off" required></label>
<label>Secret key <input name="secret" value="{secret}" autocomplete="off" required></label>
<button>Back up here</button></form>
<h2>To a USB drive</h2>
<p>Plug it in first. What's on it stays.</p>
<form method="post" action="/backup/use-drive">{token}<button>Back up to this drive</button></form>
<h2>Recovery sheet</h2>
<p>It brings your home back if this server dies.</p>
<form method="post" action="/backup/sheet">{token}<button>Show it</button></form>"""
NOW = """<p>Now it goes to <code>{}</code>. If you choose another place, a new backup starts there, and the old one stays where
it is.</p>"""
PROPOSED = """<p>One of your agents suggests <code>https://{}/{}</code>. Is that your own account? Then fill in its key.</p>"""
SHEET = """<h1>Recovery sheet</h1><p class="screen"><strong>{message}</strong></p>
<p>Print this and keep it somewhere else than your home. Anyone who has it can read your backup.</p>
<p>Lost this sheet? Print it again from your home server while it still works. If the server and the sheet are both gone,
nobody can open the backup, not even us.</p>
{qr}<p>{lines}</p>
<p>To bring your home back: plug in a new server, press its power button, and open http://otium.local:8788. Type the text
above, or scan the picture and paste what it says. Spaces don't matter.</p>
<button class="screen" onclick="print()">Print</button>"""
RESTORE = """<h1>Bring a home back</h1><p><strong>{message}</strong></p>
<p>This server has no home yet. Scan the picture on your recovery sheet and paste what it says, or type the text.
If your backup is on a USB drive, plug it in first.</p>
<p>Keep your old server switched off from now on.</p>
<form method="post" action="/backup/restore">{token}
<textarea name="sheet" rows="8" required>{sheet}</textarea><button>Bring it back</button></form>"""
RESTORING = """<meta http-equiv="refresh" content="10;url=/backup"><h1>Bring a home back</h1><p><strong>{message}</strong></p>"""


def ask_root(*lines: str) -> str:
    """Send one request to the door and return its answer."""
    with socket.socket(socket.AF_UNIX) as door:
        door.settimeout(310)
        door.connect(DOOR)
        door.sendall("\n".join(lines).encode())
        door.shutdown(socket.SHUT_WR)
        # Reason: only the end, an empty first line means something in "plan"
        return b"".join(iter(lambda: door.recv(4096), b"")).decode().rstrip()


def _words(answer: str) -> str:
    text = answer.partition(": ")[2] or answer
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


Form = Annotated[dict[str, str], Depends(_form)]


def _router(code: str, check_host: Callable[[Request], None]) -> APIRouter:
    def from_this_page(request: Request, form: Form) -> None:
        if request.method == "POST" and not hmac.compare_digest(form.get("code", "").encode(), code.encode()):
            raise HTTPException(403)

    return APIRouter(prefix="/backup", dependencies=[Depends(check_host), Depends(from_this_page)])


def _show(page: str, answer: str, code: str, **fields: str) -> HTMLResponse:
    token = f'<input type="hidden" name="code" value="{code}">'
    # Reason: a browser must not keep a page with keys on it
    return HTMLResponse(HEAD + page.format(message=_words(answer), token=token, **fields), headers={"cache-control": "no-store"})


def setup_routes(code: str, check_host: Callable[[Request], None], ask: Callable[..., str] = ask_root) -> APIRouter:
    """For a server with a home: choose where its backup goes, and see the recovery sheet."""
    routes = _router(code, check_host)

    def setup(answer: str, form: dict[str, str]) -> HTMLResponse:
        place, *proposed = ask("plan").splitlines() or [""]
        plan = NOW.format("a USB drive" if place.startswith("/") else escape(place)) if place else ""
        if proposed:
            plan += PROPOSED.format(*map(escape, proposed))
            form = dict(zip(FIELDS, proposed, strict=False)) | form
        return _show(SETUP, answer, code, plan=plan, **{name: escape(form.get(name, "")) for name in FIELDS})

    def sheet_page(answer: str) -> HTMLResponse:
        sheet = ask("sheet")
        if sheet.startswith("no:"):
            return setup(sheet, {})
        # Reason: plain text and no link, so a phone never sends the keys to a web address
        qr = segno.make(sheet, micro=False, error="m").svg_inline(scale=4)
        return _show(SHEET, answer, code, qr=qr, lines=_printed(sheet))

    @routes.get("")
    def start() -> HTMLResponse:
        return setup(ask("status"), {})

    @routes.post("/use")
    def use(form: Form) -> HTMLResponse:
        # Reason: a pasted key often brings a space or a line break along
        answer = ask("use s3", *("".join(form.get(name, "").split()) for name in FIELDS))
        return sheet_page(answer) if answer.startswith("yes:") else setup(answer, form)

    @routes.post("/use-drive")
    def use_drive() -> HTMLResponse:
        answer = ask("use drive")
        return sheet_page(answer) if answer.startswith("yes:") else setup(answer, {})

    @routes.post("/sheet")
    def sheet() -> HTMLResponse:
        return sheet_page("")

    return routes


def restore_routes(code: str, check_host: Callable[[Request], None], ask: Callable[..., str] = ask_root) -> APIRouter:
    """For a server with no home yet: bring one back from its sheet."""
    routes = _router(code, check_host)

    @routes.get("")
    def start() -> HTMLResponse:
        answer = ask("status")
        if "coming back" in answer:
            return _show(RESTORING, answer, code)
        if "no backup is set up" not in answer:
            return _show(RESTORING, "yes: your home is back. Its apps are starting.", code)
        return _show(RESTORE, "", code, sheet="")

    @routes.post("/restore")
    def restore(form: Form) -> HTMLResponse:
        sheet = form.get("sheet", "")
        answer = ask("restore", *("".join(line.split()) for line in sheet.splitlines()))
        return _show(RESTORING, answer, code) if answer.startswith("yes:") else _show(RESTORE, answer, code, sheet=escape(sheet))

    return routes
