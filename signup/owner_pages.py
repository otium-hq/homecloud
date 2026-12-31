"""The home's own pages at openclaw.<domain>, for its owner (server/owner-pages.nix)."""

import sys
from pathlib import Path

import uvicorn
from fastapi import FastAPI

import backup_page
import browser_page
import mail_page
from sign_in import SignIn


def main() -> None:
    """Serve them on this port."""
    password_file, domain, port = sys.argv[1:]
    owner = SignIn(Path(password_file).read_text().strip(), (backup_page.PATH, browser_page.PATH, mail_page.PATH))
    app = FastAPI(openapi_url=None)
    app.include_router(backup_page.owner_routes(owner))
    app.include_router(browser_page.browser_routes(owner, domain))
    app.include_router(mail_page.mail_routes(owner))
    uvicorn.run(app, host="127.0.0.1", port=int(port), access_log=False)


if __name__ == "__main__":
    main()
