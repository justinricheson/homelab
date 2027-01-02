"""Manage Technitium 15 resolvers through their loopback API."""

import hashlib
import ipaddress
import json
import secrets
import subprocess
from urllib.parse import urlencode
from urllib.request import HTTPRedirectHandler, ProxyHandler, Request, build_opener

from ansible.module_utils.basic import AnsibleModule
from ansible.module_utils.technitium_cluster import ConfigError, cluster, membership


class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, *args):
        return None


def form_value(value):
    if isinstance(value, bool):
        return str(value).lower()
    if isinstance(value, list):
        return ",".join(value)
    return str(value)


class Client:
    def __init__(self):
        self.http = build_opener(ProxyHandler({}), NoRedirect())
        self.token = None

    def call(self, path, fields=None, *, upload=None):
        headers = {}
        if self.token:
            headers["Authorization"] = f"Bearer {self.token}"
        if upload is None:
            data = urlencode({k: form_value(v) for k, v in (fields or {}).items()}).encode()
        else:
            boundary = secrets.token_hex(24)
            headers["Content-Type"] = f"multipart/form-data; boundary={boundary}"
            data = (
                f'--{boundary}\r\nContent-Disposition: form-data; name="file"; filename="app.zip"\r\n'
                'Content-Type: application/zip\r\n\r\n'
            ).encode() + upload + f"\r\n--{boundary}--\r\n".encode()
        request = Request("http://127.0.0.1:5380/api/" + path, data, headers)
        try:
            with self.http.open(request, timeout=60) as response:
                result = json.load(response)
        except (OSError, ValueError) as exc:
            raise ConfigError(f"{path}: {type(exc).__name__}") from None
        if result.get("status") != "ok":
            # Never echo API errors, which can include request data.
            raise ConfigError(f"Technitium rejected {path}")
        return result.get("response", result)

    def download(self, app):
        with self.http.open(app["url"], timeout=60) as response:
            archive = response.read()
        if hashlib.sha256(archive).hexdigest() != app["sha256"]:
            raise ConfigError("Query Logs package checksum mismatch")
        return archive


def zone_plan(client, zone, addresses, ttl):
    actions, unmanaged = [], []
    zones = client.call("zones/list")["zones"]
    current = next((z for z in zones if z["name"].lower() == zone), None)
    if current is None:
        actions.append(("zones/create", {"zone": zone, "type": "Primary"}))
        records = []
    else:
        if current["type"] != "Primary" or current.get("disabled") or current.get("internal"):
            raise ConfigError("Home zone is not an active, writable primary")
        records = client.call("zones/records/get", {
            "zone": zone, "domain": zone, "listZone": True,
        })["records"]

    desired = {}
    for label, ip in addresses.items():
        name = zone if label == "@" else f"{label}.{zone}"
        desired[name] = str(ipaddress.IPv4Address(ip))

    for record in records:
        name, kind = record["name"].lower(), record["type"]
        if kind in ("SOA", "NS", "DNSKEY", "RRSIG", "NSEC", "NSEC3", "NSEC3PARAM"):
            continue
        if name in desired and kind in ("CNAME", "ANAME", "ALIAS"):
            raise ConfigError(f"Conflicting {kind} at {name}; review before applying")
        if name not in desired or kind != "A":
            unmanaged.append(f"{name} {kind}")

    for name, ip in desired.items():
        matches = [r for r in records if r["name"].lower() == name and r["type"] == "A"]
        fields = {"zone": zone, "domain": name, "type": "A", "ttl": ttl, "ipAddress": ip}
        if not matches:
            actions.append(("zones/records/add", fields))
        elif len(matches) != 1 or matches[0]["rData"]["ipAddress"] != ip or matches[0].get("disabled"):
            raise ConfigError(f"Unexpected A record set at {name}; review before applying")
        elif matches[0]["ttl"] != ttl:
            actions.append(("zones/records/update", fields))
    return actions, sorted(set(unmanaged))


def plan(client, params):
    current = client.call("settings/get")
    listeners = ["127.0.0.1"]
    secondary = False
    if current["clusterInitialized"]:
        nodes = membership(client, params)
        if nodes.keys() != params["members"].keys():
            raise ConfigError("Incomplete membership; verify the cluster before configuring DNS")
        listeners.append(params["members"][params["node"]])
        secondary = params["node"] != params["primary"]
    if current["webServiceLocalAddresses"] != listeners:
        raise ConfigError("Unexpected management listeners")
    changes = {k: v for k, v in params["settings"].items() if not secondary and current[k] != v}
    # Technitium parses the protocol only with forwarders and otherwise defaults to UDP.
    if "forwarders" in changes or "forwarderProtocol" in changes:
        for key in ("forwarders", "forwarderProtocol"):
            changes[key] = params["settings"][key]
    actions, unmanaged = [], []
    if changes:
        actions.append(("settings/set", changes))
    if params["zone"]:
        records, unmanaged = zone_plan(client, params["zone"], params["addresses"], params["ttl"])
        actions.extend(records)
    app = params["app"]
    apps = client.call("apps/list")["apps"]
    if not any(a["name"] == app["name"] for a in apps):
        actions.append(("apps/install", {"name": app["name"]}))
    else:
        config = json.loads(client.call("apps/config/get", {"name": app["name"]})["config"])
        if not config.get("enableLogging", True):
            config["enableLogging"] = True
            actions.append(("apps/config/set", {"name": app["name"], "config": json.dumps(config)}))
    return actions, unmanaged


def reconcile(client, params, check):
    actions, unmanaged = plan(client, params)
    summary = []
    for path, fields in actions:
        if path == "settings/set":
            summary.extend(f"setting: {key}" for key in fields)
        else:
            target = fields.get("domain") or fields.get("zone") or fields["name"]
            summary.append(f"{path}: {target}")

    if actions and not check:
        archive = None
        if any(path == "apps/install" for path, _ in actions):
            archive = client.download(params["app"])
        for path, fields in actions:
            if path == "apps/install":
                client.call(path + "?" + urlencode(fields), upload=archive)
            else:
                client.call(path, fields)
        remaining, unmanaged = plan(client, params)
        if remaining:
            raise ConfigError("Configuration did not converge; run --check to inspect differences")
    return dict(changed=bool(actions), changes=summary, unmanaged=unmanaged)


def main():
    module = AnsibleModule(argument_spec=dict(
        password=dict(required=True, no_log=True),
        operation=dict(default="configure", choices=["configure", "inspect", "listen", "init", "join", "connected", "catalog", "verify"]),
        domain=dict(required=True),
        members=dict(type="dict", required=True),
        node=dict(required=True),
        primary=dict(required=True),
        primary_pin=dict(),
        settings=dict(type="dict"),
        app=dict(type="dict"),
        zone=dict(type="str"),
        addresses=dict(type="dict"),
        ttl=dict(type="int"),
    ), supports_check_mode=True, required_if=[
        ("operation", "configure", ["settings", "app", "addresses", "ttl"]),
        ("operation", "join", ["primary_pin"]),
    ])
    client = Client()
    try:
        client.token = client.call("user/login", {"user": "admin", "pass": module.params["password"]})["token"]
        try:
            action = reconcile if module.params["operation"] == "configure" else cluster
            result = action(client, module.params, module.check_mode)
        finally:
            client.call("user/logout")
    except ConfigError as exc:
        module.fail_json(msg=str(exc))
    except (OSError, ValueError, TypeError, KeyError, StopIteration, subprocess.SubprocessError) as exc:
        module.fail_json(msg=f"Unexpected Technitium response or download failure: {type(exc).__name__}")
    module.exit_json(**result)


if __name__ == "__main__":
    main()
