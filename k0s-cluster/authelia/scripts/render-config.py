#!/usr/bin/env python3
"""Fill the Authelia config from KeePass values supplied on stdin."""

import base64
import hashlib
import hmac
import json
import subprocess
import sys
from pathlib import Path


template_path, domain = sys.argv[1:]
seed, encoded_key, oidc_secret = sys.stdin.read().splitlines()
if len(seed) < 32:
    raise SystemExit("ERROR: Authelia identity seed must be at least 32 characters.")

try:
    private_key = base64.b64decode(encoded_key, validate=True)
except ValueError as exc:
    raise SystemExit("ERROR: Authelia OIDC key is not valid base64.") from exc

key_format = "PEM" if private_key.startswith(b"-----BEGIN ") else "DER"
key_result = subprocess.run(
    ["openssl", "rsa", "-traditional", "-inform", key_format, "-outform", "PEM"],
    input=private_key,
    capture_output=True,
    check=False,
)
if key_result.returncode:
    raise SystemExit("ERROR: Authelia OIDC key is not a valid RSA private key.")


def derive(label):
    return hmac.new(seed.encode(), f"authelia:{label}".encode(), hashlib.sha256).hexdigest()


def client_hash(secret, client_id):
    salt = hmac.new(derive("hmac").encode(), client_id.encode(), hashlib.sha256).digest()[:16]
    digest = hashlib.pbkdf2_hmac("sha512", secret.encode(), salt, 310000, 32)

    def encode(value):
        return base64.b64encode(value).decode().rstrip("=").replace("+", ".")

    return f"$pbkdf2-sha512$310000${encode(salt)}${encode(digest)}"


replacements = {
    "AUTHELIA_STORAGE_ENCRYPTION_KEY": derive("storage"),
    "AUTHELIA_SESSION_SECRET": derive("session"),
    "AUTHELIA_OIDC_HMAC_SECRET": derive("hmac"),
    "AUTHELIA_OIDC_SIGNING_KEY": key_result.stdout.decode(),
    "AUTHELIA_TECHNITIUM_CLIENT_SECRET": client_hash(oidc_secret, "technitium"),
    "AUTHELIA_IMMICH_CLIENT_SECRET": client_hash(oidc_secret, "immich"),
}
config = Path(template_path).read_text()
for name, value in replacements.items():
    if config.count(name) != 1:
        raise SystemExit(f"ERROR: Expected exactly one {name} placeholder in Authelia config.")
    config = config.replace(name, json.dumps(value))
print(config.replace("DOMAIN_HOME", domain), end="")
