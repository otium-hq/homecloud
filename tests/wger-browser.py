"""The owner in a real browser at wger.<domain>: signs in, opens every page in the menu, then loses the connection.

wger-browser.py LANGUAGE PASSWORD looks around and saves the session; wger-browser.py LANGUAGE again uses that session.
Prints what a person would stumble over, as JSON: other servers the pages asked, broken files, errors, and each page's words.
"""

import json
import sys
from pathlib import Path
from urllib.parse import urlsplit

from playwright.sync_api import Page, Response, expect, sync_playwright

language, *rest = sys.argv[1:]
HOME = "https://wger.example.org"
SESSION = Path(f"/tmp/session-{language}.json")
TILES = "all => all.map(tile => tile.getBoundingClientRect()).map(box => [box.x, box.y, box.width, box.height].map(Math.round))"
hosts: set[str] = set()
broken: set[str] = set()
errors: list[str] = []
words: dict[str, str] = {}


def look(page: Page, name: str) -> None:
    """Take a picture and keep the words."""
    page.wait_for_load_state("networkidle")
    page.wait_for_timeout(1000)  # charts draw themselves in
    page.screenshot(path=f"/tmp/wger-{language}-{name}.png", full_page=True)
    words[name] = page.inner_text("body")[:1500]


def keep_broken(response: Response) -> None:
    if response.status >= 400:
        broken.add(f"{response.status} {response.url}")


with sync_playwright() as playwright:
    browser = playwright.chromium.launch(channel="chromium", args=["--no-sandbox"])
    context = browser.new_context(
        locale="es-ES" if language == "es" else "en-US",
        timezone_id="America/Chicago",
        storage_state=None if rest else SESSION,
        viewport={"width": 1280, "height": 900},
    )
    context.on("request", lambda request: hosts.add(urlsplit(request.url).hostname or ""))
    context.on("response", keep_broken)
    page = context.new_page()
    page.on("pageerror", lambda error: errors.append(f"{page.url}: {error}"))
    page.on("console", lambda line: errors.append(f"{page.url}: {line.text}") if line.type == "error" else None)
    page.set_default_timeout(60_000)
    expect.set_options(timeout=60_000)
    try:
        page.goto(HOME)
        look(page, "first" if rest else "back")
        if not rest:
            tiles = page.eval_on_selector_all(".react-grid-item", TILES)
            for _ in range(5):  # each picture makes the page jump in size, which must neither blank nor shuffle the dashboard
                page.screenshot(full_page=True)
                page.wait_for_timeout(200)
            page.wait_for_timeout(2000)
            if not tiles or page.eval_on_selector_all(".react-grid-item", TILES) != tiles:
                errors.append(f"{page.url}: the tiles moved")
        if rest:
            page.locator("input[name=login]").fill("ada")
            page.locator("input[name=password]").fill(rest[0])
            page.keyboard.press("Enter")
            page.wait_for_url(lambda url: "login" not in url)
            look(page, "home")
            links = page.eval_on_selector_all("nav a[href], header a[href]", "all => all.map(a => a.href)")
            seen = {page.url}
            for number, link in enumerate(links):
                path = urlsplit(link).path
                if not link.startswith(HOME) or link.split("#")[0] in seen or "logout" in path or "/i18n/" in path:
                    continue
                seen.add(link.split("#")[0])
                page.goto(link)
                look(page, f"{number:02}-{path.strip('/').replace('/', '-')}")
            context.storage_state(path=SESSION)
            page.goto(f"{HOME}/{language}/exercise/overview")
            page.locator("a[href*='/exercise/'][href*='/view']").first.click()
            expect(page.get_by_text("scaled to 800 px").first).to_be_visible()  # the picture's title, beside its author
            expect(page.get_by_role("link", name="CC").first).to_be_visible()
            look(page, "an-exercise")
            page.goto(f"{HOME}/{language}/nutrition/ingredient/overview/")
            said, food = {"en": ("beans, black", "Beans, Black"), "es": ("frijoles negros", "Frijoles negros cocidos")}[language]
            page.get_by_role("combobox").first.press_sequentially(said, delay=50)
            expect(page.get_by_role("option").filter(has_text=food).first).to_be_visible()
            look(page, "food-search")
            page.goto(f"{HOME}/{language}/weight/overview")
            page.wait_for_load_state("networkidle")
            page.locator(".MuiFab-root").click()
            form = page.locator(".MuiModal-root")
            form.locator("input").first.fill("181")
            page.screenshot(path=f"/tmp/wger-{language}-form.png")
            before = len(errors)
            context.set_offline(True)
            form.locator("button[type=submit]").click()
            page.wait_for_timeout(5000)
            page.screenshot(path=f"/tmp/wger-{language}-offline.png")
            words["offline"] = page.inner_text("body")[-1500:]
            context.set_offline(False)
            del errors[before:]  # the browser itself reports every lost request
            if form.is_visible():
                page.wait_for_timeout(5000)  # it may send it by itself
            if form.is_visible():
                form.locator("button[type=submit]").click()
            expect(form).to_be_hidden()
            page.reload()
            look(page, "online-again")
            expect(page.get_by_text("181 lb").first).to_be_visible()
    finally:
        page.screenshot(path=f"/tmp/wger-{language}-last.png")
        print(json.dumps({"hosts": sorted(hosts), "broken": sorted(broken), "errors": errors[:40], "url": page.url, "words": words}))
