"""Build ImmichFrame's private Settings.json for the installer."""

import base64
import json
import sys
from http.client import HTTPSConnection
from pathlib import Path


KEY_NAME = "homelab-immichframe"
# https://immichframe.dev/docs/getting-started/configuration
PERMISSIONS = [
    "album.read", "album.statistics", "asset.view", "asset.read", "asset.statistics",
    "face.read", "memory.read", "person.read", "person.statistics", "tag.read",
]


def request(host, method, path, headers=None, payload=None):
    connection = HTTPSConnection(host, timeout=30)
    try:
        body = json.dumps(payload) if payload is not None else None
        connection.request(method, "/api" + path, body, {
            "Content-Type": "application/json", **(headers or {}),
        })
        response = connection.getresponse()
        if response.status == 401 and path == "/api-keys/me":
            return None
        if not 200 <= response.status < 300:
            sys.exit(f"ERROR: Immich {method} {path} returned HTTP {response.status}.")
        return json.load(response)
    finally:
        connection.close()


def provision_key(host, email, password, existing):
    login = request(host, "POST", "/auth/login", payload={"email": email, "password": password})
    auth = {"Authorization": "Bearer " + login["accessToken"]}
    try:
        keys = request(host, "GET", "/api-keys", auth)
        matches = [key for key in keys if key["name"] == KEY_NAME]
        if len(matches) > 1:
            sys.exit(f"ERROR: Multiple Immich API keys named {KEY_NAME}.")
        if not matches:
            key = request(host, "POST", "/api-keys", auth, {
                "name": KEY_NAME, "permissions": PERMISSIONS,
            })
            return key["secret"]

        key = matches[0]
        path = "/api-keys/" + key["id"]
        if set(key["permissions"]) != set(PERMISSIONS):
            request(host, "PATCH", path, auth, {"permissions": PERMISSIONS})
        if existing:
            current = request(host, "GET", "/api-keys/me", {"x-api-key": existing})
            if current and current["id"] == key["id"]:
                return existing

        # Immich only returns the secret at creation or rotation. Recover after
        # a cluster rebuild where Immich survived but the Kubernetes Secret did not.
        return request(host, "POST", path + "/rotate", auth)["secret"]
    finally:
        request(host, "POST", "/auth/logout", auth)


def main():
    email, password, frame_auth, previous = sys.stdin.read().split("\0")
    if not frame_auth or frame_auth.strip() != frame_auth or not frame_auth.isprintable():
        sys.exit("ERROR: Set immichframe-auth-secret to a nonempty single-line value without surrounding spaces.")

    settings = json.loads((Path(__file__).resolve().parent.parent / "files" / "settings.json").read_text())
    account, = settings["Accounts"]
    existing = json.loads(base64.b64decode(previous))["Accounts"][0]["ApiKey"] if previous else None
    account["ApiKey"] = provision_key(sys.argv[1], email, password, existing)
    settings["General"]["AuthenticationSecret"] = frame_auth
    json.dump(settings, sys.stdout, sort_keys=True)


if __name__ == "__main__":
    main()
