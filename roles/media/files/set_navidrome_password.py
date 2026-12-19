#!/usr/bin/env python3
"""Write Navidrome's obfuscated password for a user and bump its token epoch; password on stdin."""
import base64
import hashlib
import os
import sqlite3
import sys

from cryptography.hazmat.primitives.ciphers.aead import AESGCM

KEY = hashlib.sha256(b"just for obfuscation").digest()
NONCE_BYTES = 12


def main() -> None:
    db_path, username = sys.argv[1], sys.argv[2]
    password = sys.stdin.read().rstrip("\r\n").encode()
    nonce = os.urandom(NONCE_BYTES)
    encrypted = nonce + AESGCM(KEY).encrypt(nonce, password, None)
    encoded = base64.b64encode(encrypted).decode()

    con = sqlite3.connect(db_path)
    try:
        cur = con.execute(
            "UPDATE user SET password = ?, token_epoch = COALESCE(token_epoch, 0) + 1 WHERE user_name = ?",
            (encoded, username),
        )
        if cur.rowcount != 1:
            raise SystemExit(f"expected one Navidrome user {username!r}, updated {cur.rowcount}")
        con.commit()
    finally:
        con.close()


if __name__ == "__main__":
    main()
