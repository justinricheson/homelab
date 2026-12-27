import json
import sys
import time
from urllib.error import HTTPError, URLError
from urllib.parse import quote
from urllib.request import Request, urlopen


BASE_URL = "http://127.0.0.1:5000/api"


def request(method, path, payload=None):
    data = None if payload is None else json.dumps(payload).encode()
    req = Request(
        f"{BASE_URL}{path}",
        data=data,
        headers={"Content-Type": "application/json"},
        method=method,
    )
    try:
        with urlopen(req, timeout=15) as response:
            body = response.read()
            return response.status, json.loads(body) if body else None
    except HTTPError as error:
        return error.code, None
    except (URLError, TimeoutError) as error:
        raise RuntimeError("Could not reach Frigate's internal API.") from error


def wait_for_users():
    # The chart probes the web UI, which can be ready before the API.
    deadline = time.monotonic() + 60
    while True:
        try:
            status, users = request("GET", "/users")
            if status not in (502, 503, 504):
                return status, users
            reason = f"HTTP {status}"
        except RuntimeError as error:
            reason = str(error)
        if time.monotonic() >= deadline:
            raise SystemExit(f"ERROR: Timed out waiting for Frigate's API ({reason}).")
        time.sleep(2)


credentials = sys.stdin.read().splitlines()
if len(credentials) != 2:
    raise SystemExit("ERROR: Expected Frigate credentials on stdin.")

username, password = credentials
if len(password) < 12:
    raise SystemExit("ERROR: Frigate requires passwords to be at least 12 characters.")

status, users = wait_for_users()
if status != 200 or not isinstance(users, list):
    raise SystemExit("ERROR: Could not read Frigate users from its internal API.")

user = next((entry for entry in users if entry.get("username") == username), None)
if user is None:
    status, _ = request(
        "POST",
        "/users",
        {"username": username, "password": password, "role": "admin"},
    )
    if status not in (200, 201):
        raise SystemExit(f"ERROR: Frigate user creation failed (HTTP {status}).")
    print("Created Frigate admin user.")
else:
    status, _ = request("POST", "/login", {"user": username, "password": password})
    if status != 200:
        status, _ = request(
            "PUT",
            f"/users/{quote(username, safe='')}/password",
            {"password": password},
        )
        if status != 200:
            raise SystemExit(f"ERROR: Frigate password reconciliation failed (HTTP {status}).")
        print("Updated Frigate user password.")
    else:
        print("Frigate user password is already current.")

if user is not None and user.get("role") != "admin":
    status, _ = request(
        "PUT",
        f"/users/{quote(username, safe='')}/role",
        {"role": "admin"},
    )
    if status != 200:
        raise SystemExit(f"ERROR: Frigate admin role reconciliation failed (HTTP {status}).")
    print("Set Frigate user role to admin.")

status, users = request("GET", "/users")
if status != 200 or not any(
    entry.get("username") == username and entry.get("role") == "admin"
    for entry in users
):
    raise SystemExit("ERROR: Frigate user verification failed.")

status, _ = request("POST", "/login", {"user": username, "password": password})
if status != 200:
    raise SystemExit("ERROR: Frigate user login verification failed.")
print("Verified Frigate admin user.")
