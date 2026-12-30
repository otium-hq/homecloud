"""The server that an address's mail lives on, so its owner only types the address and a password."""

import json
import subprocess
from collections.abc import Callable
from pathlib import Path
from typing import NamedTuple

HOST = r"[a-z0-9][a-z0-9.-]*"
PROVIDERS = {"imap.gmail.com": "google", "imap.mail.me.com": "icloud", "outlook.office365.com": "microsoft"}


class Server(NamedTuple):
    """Where to sign in, always encrypted on port 993, and the user names to try, best first."""

    host: str
    users: tuple[str, ...]
    provider: str  # a name from PROVIDERS, or nothing


def look_up(domain: str) -> str:
    """What DNS, the provider and Mozilla's list say (server/pim-discovery.nix). OSError when DNS doesn't answer."""
    names = [line.split()[1] for line in Path("/etc/resolv.conf").read_text().splitlines() if line.startswith("nameserver")]
    dns = next((f"[{name}]:53" if ":" in name else f"{name}:53" for name in names if "%" not in name), "127.0.0.1:53")
    # Reason: it asks Cloudflare when it's told no server, and sends some providers the whole address, so it gets a made-up one
    command = ["pim-discovery", "--json", "email", "first", "--secure-only", "--server", dns, f"home@{domain}"]
    try:
        return subprocess.run(command, capture_output=True, text=True, timeout=60, check=True).stdout
    except subprocess.SubprocessError as trouble:
        raise OSError(f"no answer about {domain}") from trouble


def find(address: str, ask: Callable[[str], str] = look_up) -> Server | None:
    """The server of this address, or nothing when nobody knows it."""
    name, _, domain = address.partition("@")
    for found in json.loads(ask(domain)):
        place = found["endpoint"].get("tcp", {})
        if found["service"] != "imap" or (place["port"], place["security"]) != (993, "tls"):
            continue
        host, ways = place["host"].lower(), found["auth"]
        provider = PROVIDERS.get(host, "")
        if provider or not ways or "password" in ways:  # no ways: it doesn't say
            # Reason: some want the name alone, and Apple's own page says to try the other one if the first fails
            return Server(host, (name, address) if found["username"] == "home" else (address, name), provider)
    return None
