"""The owner in a real browser: signs in at element.<domain>, types the same password as the recovery key, reads Mercury
and answers. Prints every server the page asked for something."""

import json
import re
import sys
from urllib.parse import urlsplit

from playwright.sync_api import expect, sync_playwright

password, answer = sys.argv[1:]
hosts: set[str] = set()

with sync_playwright() as playwright:
    browser = playwright.chromium.launch(channel="chromium", args=["--no-sandbox"])
    context = browser.new_context(locale="en-US")
    context.on("request", lambda request: hosts.add(urlsplit(request.url).hostname or ""))
    page = context.new_page()
    page.set_default_timeout(90_000)
    expect.set_options(timeout=90_000)
    try:
        page.goto("https://element.example.org/")
        page.locator("#mx_LoginForm_username").fill("ada")
        page.locator("#mx_LoginForm_password").fill(password)
        page.locator(".mx_Login_submit").click()
        page.get_by_role("button", name="Use recovery key").click()
        page.locator("#mx_securityKey").fill(password)
        page.get_by_role("button", name="Continue").click()
        page.get_by_role("button", name="Done").click()
        page.get_by_text("Mercury", exact=True).first.click()
        expect(page.get_by_text("Good morning, Ada").last).to_be_visible()
        page.get_by_role("textbox", name=re.compile("message", re.I)).fill(answer)
        page.keyboard.press("Enter")
        expect(page.get_by_label("Your message was sent")).to_be_visible()
        expect(page.get_by_text(re.compile("Verify this (session|device)"))).to_have_count(0)
    finally:
        page.screenshot(path=f"/tmp/element-{answer}.png")
    print(json.dumps(sorted(hosts)))
