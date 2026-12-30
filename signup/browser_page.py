"""Mercury's browser, for the owner to take over: a login, a code, a captcha. At openclaw.<domain>/take-control.

GET /take-control -> the password field, or "opening" for a phone that signed in before. GET /take-control/open -> sends it
to the tab Mercury used last, on OpenClaw's own page, with a one-time token that pairs the phone or repairs its pairing.
"""

import json
import logging
import socket
from collections.abc import Callable
from typing import Annotated
from urllib.parse import urlencode

from fastapi import APIRouter, Cookie, Request
from fastapi.responses import HTMLResponse, RedirectResponse, Response

from sign_in import SignIn, Spanish, show

LOGGER = logging.getLogger(__name__)
PATH = "/take-control"
DOOR = "/run/browser-door/page"
CHAT = "agent:assistant:main"  # the owner's chat with Mercury
# The hand is OpenClaw's own button on the next page, without a word on a phone
OPENING = """<meta http-equiv="refresh" content="0;url=/take-control/open"><h1>{title}</h1><p>{opening}</p><p>{hand}</p>"""
STARTING = """<meta http-equiv="refresh" content="10;url=/take-control/open"><h1>{title}</h1><p>{starting}</p>"""
CLOSED = "<h1>{title}</h1><p>{closed}</p>"
ENGLISH = {
    "language": "en", "title": "Mercury's browser", "opening": "Opening…", "hand": "To take over, tap the hand ✋ at the top right.",
    "closed": "No page is open there right now. Ask Mercury to open it again.",
    "starting": "Mercury is still starting. This page opens by itself in a few minutes.",
}
SPANISH = {
    "language": "es", "title": "El navegador de Mercury", "opening": "Abriendo…", "hand": "Para tomar el control, toca la mano ✋ de arriba a la derecha.",
    "closed": "Ahora mismo no hay ninguna página abierta. Pídeselo a Mercury otra vez.",
    "starting": "Mercury todavía está arrancando. Esta página se abre sola en unos minutos.",
}


def ask_door() -> dict:
    """The tab to show, if there's one, and a new one-time token, from root (server/owner-pages.nix). It takes no input."""
    with socket.socket(socket.AF_UNIX) as door:
        door.settimeout(70)
        door.connect(DOOR)
        return json.loads(b"".join(iter(lambda: door.recv(4096), b"")))


def browser_routes(owner: SignIn, domain: str, openclaw: Callable[[], dict] = ask_door) -> APIRouter:
    """The page, for a phone that knows the home's password."""
    routes = APIRouter(prefix=PATH)

    @routes.get("")
    def start(spanish: Spanish, home: Annotated[str, Cookie()] = "") -> HTMLResponse:
        words = SPANISH if spanish else ENGLISH
        return show(OPENING, words) if owner.done(home) else owner.ask(words["title"], spanish)

    @routes.post("")
    async def sign_in(request: Request, spanish: Spanish) -> Response:
        return await owner.check(request, (SPANISH if spanish else ENGLISH)["title"], spanish)

    @routes.get("/open")
    def open_tab(spanish: Spanish, home: Annotated[str, Cookie()] = "") -> Response:
        if not owner.done(home):
            return RedirectResponse(PATH)
        words = SPANISH if spanish else ENGLISH
        try:
            answer = openclaw()
        except (OSError, ValueError) as trouble:
            LOGGER.warning("OpenClaw didn't answer: %s", trouble)
            return show(STARTING, words)
        if not answer["tab"]:
            return show(CLOSED, words)
        tab = urlencode({"sessionKey": CHAT, "target": "host", "profile": "openclaw", "targetId": answer["tab"]})
        token = urlencode({"bootstrapToken": answer["token"], "bootstrapProfile": "owner", "gatewayUrl": f"wss://openclaw.{domain}"})
        return RedirectResponse(f"https://openclaw.{domain}/focus/browser?{tab}#{token}", headers={"cache-control": "no-store"})

    return routes
