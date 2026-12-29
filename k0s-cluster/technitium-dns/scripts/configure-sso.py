"""Configure the DNS console after its local administrator and DNS records exist."""
import json
import sys
from urllib.parse import urlencode
from urllib.request import Request, urlopen


def configure(domain, username, password, secret):
    issuer = f"https://auth.{domain}"
    with urlopen(issuer + "/.well-known/openid-configuration", timeout=15) as response:
        if json.load(response)["issuer"] != issuer:
            raise SystemExit("Authelia discovery returned an unexpected issuer.")

    def call(path, form, token=None):
        headers = {"Authorization": f"Bearer {token}"} if token else {}
        request = Request(f"https://dns.{domain}/api/{path}", urlencode(form).encode(), headers)
        with urlopen(request, timeout=30) as response:
            result = json.load(response)
        if result.get("status") != "ok":
            raise SystemExit(f"Technitium API failed at {path} ({result.get('status')}).")
        return result

    token = call("user/login", {"user": username, "pass": password})["token"]
    try:
        call("admin/sso/set", {
            "ssoEnabled": "true",
            "ssoAuthority": issuer,
            "ssoMetadataAddress": issuer + "/.well-known/openid-configuration",
            "ssoClientId": "technitium",
            "ssoClientSecret": secret,
            "ssoScopes": "openid|email|profile|groups",
            "ssoAllowSignup": "true",
            "ssoAllowSignupOnlyForMappedUsers": "true",
            "ssoGroupMap": "technitium|Administrators",
        }, token)
    finally:
        # Changing issuer settings restarts the web listener.
        from time import sleep
        from urllib.error import URLError
        from http.client import RemoteDisconnected
        for attempt in range(10):
            try:
                call("user/logout", {}, token)
                break
            except (URLError, RemoteDisconnected):
                if attempt == 9:
                    raise
                sleep(2)
    print("Configured Technitium OIDC and administrator group mapping.")


if __name__ == "__main__":
    configure(sys.argv[1], *sys.stdin.read().split("\0"))
