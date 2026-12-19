#!/usr/bin/env python3
"""Write Jellyfin's PBKDF2-SHA512 password hash for a user; password comes on stdin."""
import hashlib
import os
import sqlite3
import sys

ITERATIONS = 210000
SALT_BYTES = 16


def main() -> None:
    db_path, username = sys.argv[1], sys.argv[2]
    password = sys.stdin.read().rstrip("\r\n").encode()
    salt = os.urandom(SALT_BYTES)
    digest = hashlib.pbkdf2_hmac("sha512", password, salt, ITERATIONS)
    encoded = (
        "$PBKDF2-SHA512$iterations=" + str(ITERATIONS) + "$"
        + salt.hex().upper() + "$" + digest.hex().upper()
    )

    con = sqlite3.connect(db_path)
    try:
        cur = con.execute("UPDATE Users SET Password = ? WHERE Username = ?", (encoded, username))
        if cur.rowcount != 1:
            raise SystemExit(f"expected one Jellyfin user {username!r}, updated {cur.rowcount}")
        con.commit()
    finally:
        con.close()


if __name__ == "__main__":
    main()
