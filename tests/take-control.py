"""The owner on a phone at openclaw.<domain>/take-control.

take-control.py sign-in PASSWORD types the password, takes over and types a name into the website; open TIMES comes back
that often; shows ADDRESS expects that website; stay keeps it open until /tmp/signed-out exists and then tries on; token TOKEN tries a one-time token. Prints the seconds until the browser showed.
"""

import sys
import time
from pathlib import Path

from playwright.sync_api import Page, expect, sync_playwright

HOME = "https://openclaw.example.org"
LINK = f"{HOME}/take-control"
step, *more = sys.argv[1:]


def shown(page: Page) -> float:
    """Wait for Mercury's browser and its button."""
    began = time.monotonic()
    expect(page.get_by_role("button", name="Take control")).to_be_visible()
    return round(time.monotonic() - began, 1)


with sync_playwright() as playwright:
    phone = {name: value for name, value in playwright.devices["Pixel 7"].items() if name != "default_browser_type"}
    # The folder is the phone's memory between two runs
    context = playwright.chromium.launch_persistent_context("/tmp/phone", channel="chromium", args=["--no-sandbox"], **phone)
    context.set_default_timeout(90_000)
    expect.set_options(timeout=90_000)
    page = context.pages[0]
    try:
        page.goto(LINK if step != "token" else f"{HOME}/#bootstrapToken={more[0]}&bootstrapProfile=owner&gatewayUrl=wss://{HOME.removeprefix('https://')}")
        if step == "sign-in":
            page.screenshot(path="/tmp/take-1-password.png")
            for password in ["guess", more[0]]:
                page.get_by_label("Your home's password").fill(password)
                page.get_by_role("button", name="Open").tap()
                if password == "guess":
                    expect(page.get_by_text("That's not the password.")).to_be_visible()
            print(shown(page))
            page.wait_for_timeout(3000)
            page.screenshot(path="/tmp/take-2-open.png")
            page.get_by_role("button", name="Take control").tap()
            expect(page.get_by_role("button", name="Release control")).to_be_visible()
            page.touchscreen.tap(200, 450)
            page.wait_for_timeout(1000)
            page.keyboard.type("ada")
            page.keyboard.press("Enter")
            page.wait_for_timeout(3000)
            page.screenshot(path="/tmp/take-3-typed.png")
            page.get_by_role("button", name="Release control").tap()
            expect(page.get_by_role("button", name="Take control")).to_be_visible()
            page.go_back()
            assert page.url == "about:blank", page.url  # where the phone was before, not the password page, which would open it again
        elif step == "open":
            for turn in range(int(more[0])):
                if turn:
                    page.goto(LINK)
                print(shown(page))
        elif step == "shows":
            expect(page.get_by_role("textbox", name="Page address")).to_have_value(more[0])
        elif step == "token":  # one nobody used before the sign-out
            expect(page.get_by_role("heading", name="Pairing link is no longer valid")).to_be_visible()
            page.screenshot(path="/tmp/take-5-token.png")
        else:
            shown(page)
            Path("/tmp/waiting").touch()
            while not Path("/tmp/signed-out").exists():
                page.wait_for_timeout(500)
            page.wait_for_timeout(5000)
            page.screenshot(path="/tmp/take-4-out.png")
            expect(page.get_by_role("button", name="Take control")).not_to_be_visible()
            page.goto(LINK)
            expect(page.get_by_label("Your home's password")).to_be_visible()
    except Exception:
        page.screenshot(path=f"/tmp/take-failed-{step}.png")
        print(page.url.partition("#")[0], page.inner_text("body")[:1500], file=sys.stderr)
        raise
    finally:
        context.close()
