"""The owner connects their mail, for Mercury to read: openclaw.<domain>/mail.

The address first, because each provider wants something else, and Microsoft no password at all. The password is saved only
after the provider took it. The page can't write that file: root does, over a socket (server/mail-door.sh).
"""

import imaplib
import logging
import re
import socket
import ssl
from collections.abc import Callable
from html import escape
from typing import Annotated
from urllib.parse import parse_qs

from fastapi import APIRouter, Cookie, Depends, HTTPException, Request
from fastapi.responses import HTMLResponse, RedirectResponse, Response

from mail_server import HOST, Server, find
from mail_words import ADDRESS, CONNECT, CONNECTED, ENGLISH, NOT_YET, SERVER_FIELD, SPANISH
from sign_in import SignIn, Spanish, show

LOGGER = logging.getLogger(__name__)
PATH = "/mail"
DOOR = "/run/mail-door/page"


def ask_door(*lines: str) -> str:
    """Send root one request and return its answer."""
    with socket.socket(socket.AF_UNIX) as door:
        door.settimeout(30)
        door.connect(DOOR)
        door.sendall("\n".join(lines).encode())
        door.shutdown(socket.SHUT_WR)
        return b"".join(iter(lambda: door.recv(4096), b"")).decode().strip()


def try_mailbox(host: str, users: tuple[str, ...], password: str) -> str | None:
    """Sign in there: the user name that worked, or nothing. OSError when the server doesn't answer."""
    for user in users:
        try:
            # Reason: without a context of ours, imaplib takes any certificate
            with imaplib.IMAP4_SSL(host, timeout=20, ssl_context=ssl.create_default_context()) as mailbox:
                mailbox.login(user, password)
                return user
        except imaplib.IMAP4.abort as trouble:  # it hung up
            raise OSError from trouble
        except (imaplib.IMAP4.error, UnicodeError):
            LOGGER.info("%s refused a sign-in", host)
    return None


async def _form(request: Request) -> dict[str, str]:
    return {name: values[0].strip() for name, values in parse_qs((await request.body()).decode()).items()}


Form = Annotated[dict[str, str], Depends(_form)]


def mail_routes(
    owner: SignIn, ask: Callable[..., str] = ask_door, find_server: Callable[[str], Server | None] = find,
    try_there: Callable[[str, tuple[str, ...], str], str | None] = try_mailbox,
) -> APIRouter:
    """The page, for a phone that knows the home's password."""
    routes = APIRouter(prefix=PATH)

    def only_the_owner(home: Annotated[str, Cookie()] = "") -> None:
        if not owner.done(home):
            raise HTTPException(303, headers={"location": PATH})

    def address_page(words: dict[str, str], message: str, address: str = "") -> HTMLResponse:
        return show(ADDRESS, words, message=words[message], address=escape(address))

    def connect_page(words: dict[str, str], address: str, server: Server | None, message: str = "", typed: str = "") -> HTMLResponse:
        if server and server.provider == "microsoft":
            return show(NOT_YET, words)
        shown = escape(address)
        steps = words[server.provider if server else "unknown"].format(address=shown)
        field = "" if server else SERVER_FIELD.format(server_label=words["server_label"], server=escape(typed))
        label = words["app_secret_label" if server and server.provider else "secret_label"].format(address=shown)
        said = words[message].format(address=shown) if message else ""
        return show(CONNECT, words, address=shown, steps=steps, server_field=field, secret_label=label, message=said)

    @routes.get("")
    def start(spanish: Spanish, home: Annotated[str, Cookie()] = "") -> HTMLResponse:
        words = SPANISH if spanish else ENGLISH
        if not owner.done(home):
            return owner.ask(words["title"], spanish)
        if address := ask("status"):
            return show(CONNECTED, words, connected=words["connected"].format(address=escape(address)))
        return address_page(words, "hello")

    @routes.post("")
    async def sign_in(request: Request, spanish: Spanish) -> Response:
        return await owner.check(request, (SPANISH if spanish else ENGLISH)["title"], spanish)

    def address_in(form: dict[str, str]) -> str | None:
        address = form.get("address", "")
        return address if re.fullmatch(r"[^@\s<>\"]+@([A-Za-z0-9][A-Za-z0-9-]*\.)+[A-Za-z0-9-]{2,}", address) else None

    @routes.post("/address", dependencies=[Depends(only_the_owner)])
    def address(form: Form, spanish: Spanish) -> HTMLResponse:
        words = SPANISH if spanish else ENGLISH
        if not (typed := address_in(form)):
            return address_page(words, "no_address", form.get("address", ""))
        try:
            return connect_page(words, typed, find_server(typed))
        except OSError:
            return address_page(words, "offline", typed)

    @routes.post("/connect", dependencies=[Depends(only_the_owner)])
    def connect(form: Form, spanish: Spanish) -> Response:
        words = SPANISH if spanish else ENGLISH
        if not (typed := address_in(form)):
            return address_page(words, "no_address", form.get("address", ""))
        host, secret = form.get("server", "").lower(), form.get("secret", "")
        try:
            found = find_server(typed)
        except OSError:
            return address_page(words, "offline", typed)
        if found is None and not re.fullmatch(HOST, host):
            return connect_page(words, typed, None, typed=host)
        if found and found.provider == "microsoft":
            return connect_page(words, typed, found)
        there = found or Server(host, (typed,), "")
        if there.provider:
            secret = "".join(secret.split())  # Reason: Google shows its app password in groups of four
        try:
            user = try_there(there.host, there.users, secret)
        except OSError as trouble:
            LOGGER.warning("%s didn't answer: %s", there.host, type(trouble).__name__)
            return connect_page(words, typed, found, "down", host)
        if user is None:
            return connect_page(words, typed, found, "refused" if there.provider else "refused_other", host)
        if ask("connect", typed, user, secret, there.host) != typed:
            return connect_page(words, typed, found, "unsaved", host)
        return RedirectResponse(PATH, status_code=303)

    @routes.post("/disconnect", dependencies=[Depends(only_the_owner)])
    def disconnect(spanish: Spanish) -> HTMLResponse:
        ask("disconnect")
        return address_page(SPANISH if spanish else ENGLISH, "hello")

    return routes
