// Signs Bitwarden's extension in Mercury's browser in to the home's vault, through the extension's own page. Runs inside
// OpenClaw's container (vault-extension.nix), with { id, vault, user, email, password, again } as JSON on stdin.
// again: the password is a new one, so whatever the extension still has is over. The browser stays on, because Bitwarden only
// fills a page while it loads: in one that has just started, a login saved meanwhile would come too late for the first page.
import { readFileSync } from "node:fs";
import { chromium } from "playwright-core";
import { callGatewayFromCli } from "openclaw/plugin-sdk/gateway-runtime";

const { id, vault, user, email, password, again } = JSON.parse(readFileSync(0, "utf8"));
const browser = (method, path) => callGatewayFromCli("browser.request", { json: true, timeout: "60000" }, { method, path }, { scopes: ["operator.admin"] });

await browser("POST", "/start"); // or it's on already
const chrome = await chromium.connectOverCDP("http://127.0.0.1:18800");
const button = (page, name) => page.getByRole("button", { name, exact: true });
const inside = (page) => button(page, "Vault").or(page.getByRole("link", { name: "Vault", exact: true })).first();
const address = (page) => page.getByLabel("Email address");
const open = async () => {
  const page = await chrome.contexts()[0].newPage();
  // Reason: a browser that has just started needs some seconds until it has its extensions. And a window that opens before the
  // rest of Bitwarden is up stays empty until it's loaded again
  for (const end = Date.now() + 90_000; ;) {
    try {
      await page.goto(`chrome-extension://${id}/popup/index.html`);
      await inside(page).or(button(page, "Skip")).or(button(page, "Log in")).or(address(page)).first().waitFor({ timeout: 10_000 });
      return page;
    } catch (error) { if (Date.now() > end) throw error; await page.waitForTimeout(1000); }
  }
};

// Has the vault's logins fetched now, through the message that Bitwarden's own windows send for it
const fetchLogins = (page) => page.evaluate(() => new Promise((done, failed) => {
  const requestId = crypto.randomUUID();
  setTimeout(() => failed(new Error("the logins didn't come")), 60_000);
  chrome.runtime.onMessage.addListener((message) => {
    if (message.command !== "fullSyncFinished" || message.requestId !== requestId) return;
    message.successfully ? done() : failed(new Error(`no logins: ${message.errorMessage}`));
  });
  chrome.runtime.sendMessage({ command: "doFullSync", forceSync: true, options: {}, requestId });
}));

const signIn = async () => {
  let page = await open();
  if (again) {
    // Reason: it finds out about a new password by itself, but only some seconds later, and would look signed in until then
    await page.evaluate(async () => { await chrome.storage.local.clear(); await chrome.storage.session.clear(); });
    await page.evaluate(() => chrome.runtime.reload()).catch(() => {}); // it closes its own pages
    page = await open();
  }
  if (await inside(page).isVisible()) { await fetchLogins(page); return "still signed in"; }

  // Bitwarden's own names for its settings: the home's server, never lock, and fill a login when a page asks for one. Before
  // the sign-in, because it keeps the key for the next start only when it's told so by then
  await page.evaluate(async ([user, base]) => {
    const keep = (value) => ({ __json__: true, value: JSON.stringify(value) });
    await chrome.storage.local.set({
      global_environment_environment: keep({ region: "Self-hosted", urls: { base } }),
      [`user_${user}_vaultTimeoutSettings_vaultTimeout`]: keep("never"),
      [`user_${user}_autofillSettings_autofillOnPageLoad`]: keep(true),
      [`user_${user}_autofillSettings_autofillOnPageLoadDefault`]: keep(true),
    });
  }, [user, vault]);
  await page.reload();
  // It shows an introduction once, then a welcome, then the sign-in: from wherever it is to the address
  for (const next of [button(page, "Skip"), button(page, "Log in")]) await page.addLocatorHandler(next, () => next.click());
  await address(page).fill(email);
  await page.removeLocatorHandler(button(page, "Log in")); // the sign-in's own button has the same name
  await button(page, "Continue").click();
  const secret = page.getByLabel("Master password").first();
  await secret.fill(password);
  await secret.press("Enter");
  await inside(page).waitFor({ timeout: 45_000 });
  await fetchLogins(page);
  return "signed in";
};

try {
  console.log(await signIn());
} catch (error) {
  // Reason: Playwright's errors quote what it was typing, and this one goes into the journal
  throw new Error(error.stack.replaceAll(password, "(the password)"));
} finally {
  await Promise.all(chrome.contexts()[0].pages().filter((page) => page.url().startsWith(`chrome-extension://${id}/`)).map((page) => page.close()));
}
process.exit();
