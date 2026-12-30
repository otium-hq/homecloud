"""Lets the owner into the home's own pages on openclaw.<domain>, with the home's password, once per phone.

The cookie is made from the password, so a new password makes every old one worthless.
"""

import asyncio
import hashlib
import hmac
from collections.abc import Mapping
from typing import Annotated
from urllib.parse import parse_qs

from fastapi import Depends, Header, Request
from fastapi.responses import HTMLResponse, RedirectResponse, Response

from store import speaks_spanish

YEAR = 365 * 24 * 3600
HEAD = """<!doctype html><html lang="{language}"><meta name="viewport" content="width=device-width"><title>Mercury</title>
<style>body{{max-width:30em;margin:2em auto;padding:0 1em;font:1.1em system-ui}}input,button{{width:100%;box-sizing:border-box;padding:.7em;margin:.4em 0;font:inherit}}</style>"""
PASSWORD = """<h1>{title}</h1><p>{message}</p><form method="post">
<label>{label} <input type="password" name="password" autocomplete="current-password" autofocus required></label><button>{open}</button></form>
<script>
// Reason: a form that's sent the normal way stays behind the page it opens, and going back there would open that again
document.forms[0].onsubmit = async (event) => {{
  event.preventDefault();
  const answer = await fetch("", {{ method: "POST", body: new URLSearchParams(new FormData(event.target)) }}).catch(() => null);
  if (!answer) return event.target.submit(); // no connection: the browser says so
  if (answer.redirected) return location.reload();
  document.write(await answer.text());
  document.close();
}};
</script>"""
ENGLISH = {
    "language": "en", "label": "Your home's password", "open": "Open", "ask": "You only do this once on this phone.",
    "wrong": "That's not the password.",
}
SPANISH = {
    "language": "es", "label": "La contraseña de tu casa", "open": "Abrir", "ask": "Solo lo haces una vez en este teléfono.",
    "wrong": "Esa no es la contraseña.",
}


def _is_spanish(accept_language: Annotated[str, Header()] = "en") -> bool:
    return speaks_spanish(accept_language)


Spanish = Annotated[bool, Depends(_is_spanish)]


def show(page: str, words: Mapping[str, str], **more: str) -> HTMLResponse:
    """A page that no browser keeps."""
    return HTMLResponse((HEAD + page).format(**words | more), headers={"cache-control": "no-store"})


class SignIn:
    """The home's password at a page's door. A wrong one takes `wait` seconds."""

    def __init__(self, password: str, paths: tuple[str, ...], wait: float = 1) -> None:
        """`paths` are all the pages that one sign-in opens."""
        self._password, self._paths, self._wait = password, paths, wait
        self._known = hmac.new(password.encode(), b"owner", hashlib.sha256).hexdigest()

    def done(self, home: str) -> bool:
        """Whether this cookie is from the password that counts now."""
        return hmac.compare_digest(home.encode(), self._known.encode())

    def ask(self, title: str, spanish: bool, message: str = "ask") -> HTMLResponse:
        """The password field."""
        words = SPANISH if spanish else ENGLISH
        return show(PASSWORD, words, title=title, message=words[message])

    async def check(self, request: Request, title: str, spanish: bool) -> Response:
        """What was typed there: back to the same page with the cookie, or the field again."""
        typed = parse_qs((await request.body()).decode()).get("password", [""])[0]
        if not hmac.compare_digest(typed.strip().encode(), self._password.encode()):
            await asyncio.sleep(self._wait)
            return self.ask(title, spanish, "wrong")
        answer = RedirectResponse(request.url.path, status_code=303)
        for path in self._paths:
            answer.set_cookie("home", self._known, max_age=YEAR, path=path, secure=True, httponly=True, samesite="lax")
        return answer
