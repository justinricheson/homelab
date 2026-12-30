import asyncio
import json
import sys
from urllib.error import HTTPError, URLError
from urllib.parse import urlencode
from urllib.request import Request, urlopen

import aiohttp


BASE_URL = "http://127.0.0.1:8123"
CLIENT_ID = "http://localhost:8123/"


def request(method, path, payload=None, form=False):
    if payload is None:
        data = None
    elif form:
        data = urlencode(payload).encode()
    else:
        data = json.dumps(payload).encode()
    headers = {
        "Content-Type": "application/x-www-form-urlencoded" if form else "application/json"
    }
    req = Request(f"{BASE_URL}{path}", data=data, headers=headers, method=method)
    try:
        with urlopen(req, timeout=20) as response:
            body = response.read()
            return response.status, json.loads(body) if body else None
    except HTTPError as error:
        return error.code, None
    except URLError as error:
        raise RuntimeError("Could not reach Home Assistant's internal API.") from error


def login(username, password):
    status, flow = request(
        "POST",
        "/auth/login_flow",
        {
            "client_id": CLIENT_ID,
            "handler": ["homeassistant", None],
            "redirect_uri": CLIENT_ID,
        },
    )
    if status != 200 or not isinstance(flow, dict) or not flow.get("flow_id"):
        return None

    status, result = request(
        "POST",
        f"/auth/login_flow/{flow['flow_id']}",
        {"client_id": CLIENT_ID, "username": username, "password": password},
    )
    if status != 200 or not isinstance(result, dict) or not result.get("result"):
        return None

    status, token = request(
        "POST",
        "/auth/token",
        {
            "client_id": CLIENT_ID,
            "grant_type": "authorization_code",
            "code": result["result"],
        },
        form=True,
    )
    if status != 200 or not isinstance(token, dict):
        return None
    return token.get("access_token")


async def configure_owner(access_token, password_change=None):
    async with aiohttp.ClientSession() as session:
        async with session.ws_connect(f"{BASE_URL}/api/websocket") as ws:
            message = await ws.receive_json(timeout=20)
            if message.get("type") != "auth_required":
                raise RuntimeError("Unexpected Home Assistant WebSocket response.")
            await ws.send_json({"type": "auth", "access_token": access_token})
            message = await ws.receive_json(timeout=20)
            if message.get("type") != "auth_ok":
                raise RuntimeError("Home Assistant rejected the owner session.")

            async def command(request_id, method, **fields):
                await ws.send_json({"id": request_id, "type": method, **fields})
                reply = await ws.receive_json(timeout=20)
                if reply.get("id") != request_id or not reply.get("success"):
                    raise RuntimeError(f"Home Assistant rejected {method}.")
                return reply.get("result")

            if password_change:
                await command(
                    1, "config/auth_provider/homeassistant/change_password",
                    current_password=password_change[0], new_password=password_change[1],
                )

            panel = "homelab-home"
            dashboards = await command(2, "lovelace/dashboards/list")
            if not any(d.get("url_path") == panel for d in dashboards):
                raise RuntimeError("Home dashboard missing. Leaving the default unchanged.")
            core = (await command(3, "frontend/get_system_data", key="core"))["value"] or {}
            if core.get("default_panel") != panel:
                await command(4, "frontend/set_system_data", key="core",
                              value={**core, "default_panel": panel})
                saved = await command(5, "frontend/get_system_data", key="core")
                if saved["value"].get("default_panel") != panel:
                    raise RuntimeError("Could not verify the default dashboard.")
            print("Verified Home as the default dashboard.")


def create_owner(username, password):
    status, steps = request("GET", "/api/onboarding")
    if status != 200 or not isinstance(steps, list):
        return False
    user_step = next((step for step in steps if step.get("step") == "user"), None)
    if user_step is None or user_step.get("done"):
        return False

    status, _ = request(
        "POST",
        "/api/onboarding/users",
        {
            "client_id": CLIENT_ID,
            "name": username,
            "username": username,
            "password": password,
            "language": "en",
        },
    )
    if status not in (200, 201):
        raise RuntimeError(f"Home Assistant owner creation failed (HTTP {status}).")
    print("Created the Home Assistant owner account.")
    print("Complete the remaining Home Assistant onboarding steps in the UI.")
    return True


credentials = sys.stdin.buffer.read().split(b"\0")
if len(credentials) != 3:
    raise SystemExit("ERROR: Expected Home Assistant credentials on stdin.")
username, password, old_password = [value.decode() for value in credentials]

create_owner(username, password)

access_token = login(username, password)
if access_token:
    print("Home Assistant owner credentials are already current.")
    asyncio.run(configure_owner(access_token))
    raise SystemExit(0)

if old_password and old_password != password:
    access_token = login(username, old_password)
    if access_token:
        asyncio.run(configure_owner(access_token, (old_password, password)))
        if not login(username, password):
            raise SystemExit("ERROR: Home Assistant owner password verification failed.")
        print("Updated the Home Assistant owner password.")
        raise SystemExit(0)

status, steps = request("GET", "/api/onboarding")
if status == 200 and isinstance(steps, list):
    user_step = next((step for step in steps if step.get("step") == "user"), None)
    if user_step and user_step.get("done"):
        print("Home Assistant owner exists; onboarding is still in progress.")
        print("Complete the remaining onboarding steps in the UI before password reconciliation.")
        raise SystemExit(0)

raise SystemExit(
    "ERROR: Could not authenticate as the Home Assistant owner with the current or previous KeePass password."
)
