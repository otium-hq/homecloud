"""The code for a new phone, shown on the home's own network for a few minutes after a press of the power button.

GET / -> a page for a person, in Spanish if their browser asks for it. GET /code -> {"code", "domain", "signs_out_phone"} for setup, which reads it by itself.
Each start makes a new code and drops the last one. POST /sign-out?code= -> signs a lost phone out now.
/backup -> backups and the recovery sheet; on a server with no home yet, bringing one back (backup_page.py).
Runs as its own process, so nothing answers outside that window. The unit limits who can connect.
"""

import hmac
import json
import secrets
import sys
from contextlib import closing
from html import escape
from pathlib import Path
from typing import Annotated

import uvicorn
from fastapi import FastAPI, Header, HTTPException, Query, Request
from fastapi.responses import HTMLResponse, RedirectResponse

from backup_page import restore_routes, setup_routes
from store import connect, new_code, phone_signed_in, sign_out_now, sign_out_status, speaks_spanish

NAME = "otium.local"
PAGE = """<!doctype html><html lang="en"><meta name="viewport" content="width=device-width"><title>New phone</title>
<h1>Set up a new phone</h1>
{internet}<p><strong>{status}</strong></p>
<details><summary>Show the code</summary><p><code translate="no">{code}</code></p></details>
<details><summary>My phone is lost</summary>
<p>It loses access to everything in your home. You can set up a new phone any time.</p>
<form method="post" action="/sign-out?code={code}"><button>Sign it out now</button></form></details>
<p><a href="/backup">Backup and recovery sheet</a></p>"""
PAGE_SPANISH = """<!doctype html><html lang="es"><meta name="viewport" content="width=device-width"><title>Teléfono nuevo</title>
<h1>Configurar un teléfono nuevo</h1>
{internet}<p><strong>{status}</strong></p>
<details><summary>Mostrar el código</summary><p><code translate="no">{code}</code></p></details>
<details><summary>He perdido mi teléfono</summary>
<p>Dejará de tener acceso a todo lo de tu casa. Puedes configurar un teléfono nuevo cuando quieras.</p>
<form method="post" action="/sign-out?code={code}"><button>Desconectarlo ahora</button></form></details>
<p><a href="/backup">Copia de seguridad y hoja de recuperación</a></p>"""

# What router/claim.sh says about our router and its internet line. Nothing for one that works
ROUTER = Path("/run/otium/router.json")
AWAY = "Away from home, your phone can't reach your home. "
AWAY_SPANISH = "Fuera de casa, tu teléfono no puede conectarse a tu casa. "
INTERNET = {
    "none": "Your home has no internet. Check that your provider's box is on, and the cable from it to your router.",
    "private": AWAY
    + "There's another router between yours and the internet, usually your provider's box. Ask them to set it to bridge mode.",
    "shared": AWAY + "Your internet provider shares your address with other customers. Ask them for a public IPv4 address.",
    "not-ours": "Your router was set up by another home, so yours can't set it up. "
    + "If no other home uses it, hold its reset button for 10 seconds while it's on. That erases everything on it, "
    + "and your home sets it up again within a few minutes. Then use the Wi-Fi name and password on the label.",
}
INTERNET_SPANISH = {
    "none": "Tu casa no tiene internet. Comprueba que el aparato de tu operador está encendido, y el cable que va de él a tu router.",
    "private": AWAY_SPANISH
    + "Hay otro router entre el tuyo e internet, normalmente el aparato de tu operador. Pídele que lo ponga en modo puente.",
    "shared": AWAY_SPANISH
    + "Tu operador comparte tu dirección de internet con otros clientes. Pídele una dirección IPv4 pública.",
    "not-ours": "Otra casa configuró tu router, así que la tuya no puede configurarlo. "
    + "Si ninguna otra casa lo usa, mantén pulsado su botón de reset 10 segundos con el router encendido. Eso borra todo lo que "
    + "tiene, y tu casa lo vuelve a configurar en unos minutos. Después usa el nombre y la contraseña del wifi que están en la etiqueta.",
}


def _internet(router: Path, spanish: bool) -> str:
    """What's wrong with the router or its internet line, as HTML. Empty when it works, or when the router isn't one of ours."""
    try:
        state = json.loads(router.read_text())["internet"]
    except FileNotFoundError:
        return ""
    problem = (INTERNET_SPANISH if spanish else INTERNET).get(state)
    return f"<p>{escape(problem)}</p>\n" if problem else ""


def _check_host(request: Request) -> None:
    # Reason: a website open on a home device can point its own name here, and then read what we answer
    if request.url.hostname not in (NAME, request.scope["server"][0]):
        raise HTTPException(403)


def create_app(db_path: Path, domain: str, router: Path = ROUTER) -> FastAPI:
    """Make a new code and build the app that shows it."""
    code = new_code(db_path)
    app = FastAPI(openapi_url=None)
    app.include_router(setup_routes(code, _check_host))

    @app.get("/", response_class=HTMLResponse)
    def page(request: Request, accept_language: Annotated[str, Header()] = "en") -> str:
        _check_host(request)
        spanish = speaks_spanish(accept_language)
        with closing(connect(db_path)) as db:
            signed_in = phone_signed_in(db)
        if spanish:
            idle = "Esto desconecta tu teléfono actual." if signed_in else "No hay ningún teléfono conectado."
            working = "Desconectando tu teléfono anterior. Puede tardar un minuto."
        else:
            idle = "This signs out your current phone." if signed_in else "No phone is signed in."
            working = "Signing out your old phone. This can take a minute."
        status = sign_out_status(db_path, working, spanish) or idle
        return (PAGE_SPANISH if spanish else PAGE).format(internet=_internet(router, spanish), status=escape(status), code=code)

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


def create_restore_app() -> FastAPI:
    """What a server with no home yet shows: only the way to bring one back."""
    app = FastAPI(openapi_url=None)
    app.include_router(restore_routes(secrets.token_urlsafe(24), _check_host))
    app.get("/")(lambda: RedirectResponse("/backup"))
    return app


if __name__ == "__main__":
    db_file, domain, port = sys.argv[1:]
    page_app = create_app(Path(db_file), domain) if domain else create_restore_app()
    # Reason: IPv4 only; over IPv6 a home device can have a public address, so "from the home" is hard to tell
    uvicorn.run(page_app, host="0.0.0.0", port=int(port), access_log=False)
