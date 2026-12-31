"""Use ADM's web interface to mount encrypted shares and verify the result."""

import json
import sys
import time
from http.client import HTTPException
from urllib.error import HTTPError
from urllib.parse import urlencode
from urllib.request import HTTPRedirectHandler, build_opener, urlopen


class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, *args):
        return None


def wait_for_adm(base):
    print(f"Waiting up to 5 minutes for ADM at {base}...", flush=True)
    deadline = time.monotonic() + 300
    while (remaining := deadline - time.monotonic()) > 0:
        try:
            # Probe the public portal so retries never submit credentials.
            with urlopen(f"{base}/portal/", timeout=min(5, remaining)) as response:
                if response.status == 200:
                    return
        except (OSError, HTTPException):
            pass
        time.sleep(max(0, min(5, deadline - time.monotonic())))
    raise RuntimeError(f"ADM at {base} was not ready after 5 minutes.")


def main(base, *shares):
    username, password, key = sys.stdin.buffer.read().split(b"\0")
    client = build_opener(NoRedirect)
    sid = None

    def request(action, form=None, **params):
        path = "login.cgi" if action in ("login", "logout") else "accessControl/share.cgi"
        if sid:
            params["sid"] = sid
        query = urlencode(dict(act=action, **params))
        body = urlencode(form).encode() if form is not None else None
        try:
            with client.open(f"{base}/portal/apis/{path}?{query}", body, timeout=30) as response:
                result = json.load(response)
        except HTTPError as exc:
            raise RuntimeError(f"ADM {action} returned HTTP {exc.code}.") from None
        except (OSError, ValueError) as exc:
            raise RuntimeError(f"ADM {action} failed ({type(exc).__name__}).") from None
        if not isinstance(result, dict) or result.get("success") is not True:
            raise RuntimeError(f"ADM rejected {action}.")
        return result

    def mounted(name):
        result = request("list", tab="share", key="", sort="NAME", ascend=1,
                         page=1, start=0, limit=100)
        for row in result["datas"]:
            if row["name"] == name:
                # ADM reports (status, encrypt) as (2, 1) locked or (0, 2) mounted.
                state = row["status"], row["encrypt"]
                if state == (0, 2):
                    return True
                if state == (2, 1):
                    return False
                raise RuntimeError("Unrecognized share state. Check ADM.")
        raise RuntimeError("Share missing from ADM's list.")

    def unlock(name):
        if mounted(name):
            print(f"{name} is already mounted.")
            return
        print(f"Unlocking {name}...", flush=True)
        try:
            request("mount", {"name": name, "encrypt_key": key})
        except RuntimeError as exc:
            # A proxy timeout can occur after ADM has accepted the mount.
            print(f"{exc} Checking {name} before reporting failure.", file=sys.stderr)
        for attempt in range(11):
            if attempt:
                time.sleep(2)
            if mounted(name):
                print(f"{name} is mounted.")
                return
        raise RuntimeError("Still locked. Check the encryption password and ADM.")

    wait_for_adm(base)
    session = request("login", {"account": username, "password": password, "two-step-auth": "true"})
    sid = session.get("sid")
    if not sid:
        raise RuntimeError("No ADM session returned. Check login requirements in ADM.")
    failed = False
    try:
        for name in shares:
            try:
                unlock(name)
            except RuntimeError as exc:
                print(f"ERROR: {name}: {exc}", file=sys.stderr)
                failed = True
    finally:
        try:
            request("logout", {})
        except RuntimeError as exc:
            print(f"WARNING: {exc}", file=sys.stderr)
    return int(failed)


if __name__ == "__main__":
    try:
        sys.exit(main(*sys.argv[1:]))
    except RuntimeError as exc:
        sys.exit(f"ERROR: {exc}")
    except Exception as exc:
        # Library exceptions can include the request URL and ADM session ID.
        sys.exit(f"ERROR: Unexpected ADM response or connection error ({type(exc).__name__}).")
