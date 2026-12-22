#!/usr/bin/env python3
# <xbar.title>Syncthing</xbar.title>
# <xbar.desc>Mac and k0s sync status for homelab-sync</xbar.desc>
# <swiftbar.hideAbout>true</swiftbar.hideAbout>
# <swiftbar.hideRunInTerminal>true</swiftbar.hideRunInTerminal>

import json
import os
import time
import xml.etree.ElementTree as ET
from pathlib import Path
from urllib.request import build_opener, ProxyHandler, Request

URL = "http://127.0.0.1:8384"
FOLDER = "homelab-sync"
CONFIG = Path.home() / "Library/Application Support/Syncthing/config.xml"
ICONS = {
    "ok": "arrow.triangle.2.circlepath",
    "busy": "arrow.triangle.2.circlepath.circle.fill",
    "error": "exclamationmark.circle.fill",
    "paused": "pause.circle",
}
COLORS = {"busy": "#FFCC00", "error": "#FF453A"}


def show(state, message, details=()):
    color = f" sfcolor={COLORS[state]}" if state in COLORS else ""
    print(f":{ICONS[state]}: | symbolize=true sfsize=16 valign=-1{color} tooltip='Syncthing • {message}'")
    print("---")
    print(f"Syncthing · {message}")
    print("Mac ↔ k0s   ·   homelab-sync")
    if details:
        print("---")
        print(*details, sep="\n")
    print("---")
    print(f"Open Syncthing | href={URL}/")
    print("Refresh | refresh=true")


def amount(value):
    for unit in ("B", "KiB", "MiB", "GiB", "TiB"):
        if value < 1024 or unit == "TiB":
            return f"{value:.0f} B" if unit == "B" else f"{value:.1f} {unit}"
        value /= 1024


def rates(peer):
    directory = os.getenv("SWIFTBAR_PLUGIN_CACHE_PATH")
    if not directory:
        return []
    cache = Path(directory) / "traffic.json"
    now = time.monotonic()
    down, up = peer["inBytesTotal"], peer["outBytesTotal"]
    try:
        cache.parent.mkdir(parents=True, exist_ok=True)
        previous = json.loads(cache.read_text()) if cache.exists() else None
        cache.write_text(json.dumps([now, down, up]))
        if previous:
            last, rx, tx = previous
            dt = now - last
            if 0 < dt < 60 and down >= rx and up >= tx:
                return [f"↓ {amount((down - rx) / dt)}/s     ↑ {amount((up - tx) / dt)}/s"]
    except (OSError, ValueError, TypeError):
        pass
    return []


def main():
    config = ET.parse(CONFIG)
    device = config.find("device[@name='k0s']")
    if device is None:
        return show("error", "k0s device missing")
    device_id = device.attrib["id"]
    client = build_opener(ProxyHandler({}))

    def get(path):
        request = Request(f"{URL}/rest/{path}", headers={"X-API-Key": config.findtext("gui/apikey")})
        with client.open(request, timeout=2) as response:
            return json.load(response)

    peer = get("system/connections")["connections"][device_id]
    folder = get(f"config/folders/{FOLDER}")
    if folder["paused"] or peer["paused"]:
        return show("paused", "Paused on Mac")
    if not peer["connected"]:
        return show("error", "k0s disconnected")

    local = get(f"db/status?folder={FOLDER}")
    remote = get(f"db/completion?folder={FOLDER}&device={device_id}")
    incoming = local["needTotalItems"]
    outgoing = remote["needItems"] + remote["needDeletes"]
    details = [
        f"To Mac   ·   {incoming} pending   ·   {amount(local['needBytes'])}",
        f"To k0s   ·   {outgoing} pending   ·   {amount(remote['needBytes'])}",
        *rates(peer),
    ]
    if (local.get("invalid") or local.get("pullErrors")
            or local.get("errors") or local["state"] == "error"):
        show("error", "Folder error", details)
    elif remote["remoteState"] == "paused":
        show("paused", "Paused on k0s", details)
    elif remote["remoteState"] == "notSharing":
        show("error", "Folder not shared by k0s", details)
    elif remote["remoteState"] != "valid" or local["state"] != "idle":
        label = {"scanning": "Scanning", "syncing": "Syncing"}.get(local["state"], "Checking sync")
        show("busy", label, details)
    elif incoming or outgoing or local["needBytes"] or remote["needBytes"]:
        show("busy", "Syncing", details)
    else:
        show("ok", "Up to date", details)


try:
    main()
except (OSError, ET.ParseError, ValueError, KeyError, TypeError):
    show("error", "Syncthing status unavailable")
