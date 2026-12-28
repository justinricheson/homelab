#!/usr/bin/env python3

import hashlib
import http.cookiejar
import json
import os
import ssl
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request
from datetime import datetime, timezone
from pathlib import Path


EXPORT_PATH = "/cgi-bin/configFileExport.backup?action=All"


def required_value(values, name):
    value = values.get(name)
    if value is None or value == "":
        raise RuntimeError(f"Missing required device value: {name}")
    return value


def read_secret(secret_dir, name):
    try:
        return (secret_dir / name).read_text().rstrip("\r\n")
    except OSError:
        raise RuntimeError(f"Missing device secret file: {name}") from None


def request_json(opener, url, payload, session=None):
    headers = {"Accept": "application/json", "Content-Type": "application/json"}
    if session:
        headers["Cookie"] = f"WebClientHttpSessionID={session}"
    request = urllib.request.Request(
        url,
        data=json.dumps(payload).encode("utf-8"),
        headers=headers,
        method="POST",
    )
    try:
        with opener.open(request, timeout=30) as response:
            return json.load(response)
    except urllib.error.HTTPError as error:
        raise RuntimeError(f"Camera RPC request failed with HTTP {error.code}") from None
    except urllib.error.URLError as error:
        raise RuntimeError(f"Could not connect to camera: {error.reason}") from None
    except (ValueError, json.JSONDecodeError):
        raise RuntimeError("Camera returned an invalid RPC response") from None


def login(opener, base_url, username, password):
    login_url = f"{base_url}/RPC2_Login"
    challenge = request_json(
        opener,
        login_url,
        {
            "method": "global.login",
            "params": {
                "userName": username,
                "password": "",
                "clientType": "Web3.0",
                "loginType": "Direct",
            },
            "id": 1,
        },
    )
    params = challenge.get("params") or {}
    realm = params.get("realm")
    random = params.get("random")
    temporary_session = challenge.get("session")
    if not realm or not random or not temporary_session:
        error_code = (challenge.get("error") or {}).get("code", "unknown")
        raise RuntimeError(f"Camera login challenge was incomplete (error code {error_code})")

    password_hash = hashlib.md5(f"{username}:{realm}:{password}".encode()).hexdigest().upper()
    response_hash = hashlib.md5(f"{username}:{random}:{password_hash}".encode()).hexdigest().upper()
    authenticated = request_json(
        opener,
        login_url,
        {
            "method": "global.login",
            "params": {
                "userName": username,
                "password": response_hash,
                "clientType": "Web3.0",
                "authorityType": "Default",
                "passwordType": "Default",
            },
            "id": 2,
            "session": temporary_session,
        },
        temporary_session,
    )
    if not authenticated.get("result"):
        error_code = (authenticated.get("error") or {}).get("code", "unknown")
        raise RuntimeError(f"Camera login was rejected (error code {error_code})")
    return str(authenticated.get("session") or temporary_session)


def fetch_backup(opener, url, session):
    request = urllib.request.Request(
        url,
        headers={
            "Accept": "application/octet-stream, */*",
            "Cookie": f"WebClientHttpSessionID={session}",
        },
        method="GET",
    )
    try:
        with opener.open(request, timeout=120) as response:
            content = response.read()
            content_length = response.headers.get("Content-Length", "")
            if content_length.isdigit() and int(content_length) != len(content):
                raise RuntimeError("Camera configuration download was incomplete")
            content_type = response.headers.get("Content-Type", "").split(";", 1)[0].lower()
    except urllib.error.HTTPError as error:
        raise RuntimeError(f"Camera export request failed with HTTP {error.code}") from None
    except urllib.error.URLError as error:
        raise RuntimeError(f"Could not download camera configuration: {error.reason}") from None

    if content_type in ("text/html", "application/json", "text/plain"):
        raise RuntimeError(f"Camera returned {content_type} instead of a configuration file")
    if not content:
        raise RuntimeError("Camera returned an empty configuration file")
    if content.lstrip().startswith((b"<", b"{", b"[")):
        raise RuntimeError("Camera returned a login/error page instead of a configuration file")
    return content


def save_backup(directory, filename, content):
    target = directory / filename
    with tempfile.NamedTemporaryFile(
        dir=directory,
        prefix=".backup-",
        suffix=".partial",
        delete=False,
    ) as partial:
        partial_path = Path(partial.name)
        partial.write(content)
        partial.flush()
        os.fsync(partial.fileno())
    os.chmod(partial_path, 0o600)
    partial_path.replace(target)
    print(f"Saved {target.name} ({len(content)} bytes)")


def retain_backups(directory, retention_days, keep_newest):
    backups = sorted(
        directory.glob("config-*.backup"),
        key=lambda item: item.stat().st_mtime,
        reverse=True,
    )
    protected = set(backups[:keep_newest])
    cutoff = time.time() - retention_days * 86400
    for backup in backups:
        if backup not in protected and backup.stat().st_mtime < cutoff:
            backup.unlink()


def logout(opener, base_url, session):
    try:
        request_json(
            opener,
            f"{base_url}/RPC2",
            {
                "method": "global.logout",
                "params": None,
                "id": 3,
                "session": session,
            },
            session,
        )
    except RuntimeError:
        pass


def main():
    if len(sys.argv) != 4:
        raise RuntimeError("Expected arguments: device-values.json secrets-directory backup-directory")
    values_path, secrets_path, output_path = map(Path, sys.argv[1:])
    values = json.loads(values_path.read_text())
    host = required_value(values, "host")
    port = int(values.get("port", 80))
    retention_days = int(values.get("retentionDays", 30))
    keep_newest = int(values.get("keepNewest", 3))
    username = read_secret(secrets_path, "username")
    password = read_secret(secrets_path, "password")

    if any(char in host for char in "/?#@") or not 1 <= port <= 65535:
        raise RuntimeError("Invalid camera host or port")
    if retention_days < 0 or keep_newest < 1:
        raise RuntimeError("Retention days must be nonnegative and at least one backup must be retained")

    base_url = f"http://{host}:{port}"
    export_url = f"{base_url}{EXPORT_PATH}"
    cookie_jar = http.cookiejar.CookieJar()
    opener = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(cookie_jar))
    session = None
    try:
        session = login(opener, base_url, username, password)
        content = fetch_backup(opener, export_url, session)
        output_path.mkdir(parents=True, exist_ok=True)
        timestamp = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%SZ")
        save_backup(output_path, f"config-{timestamp}.backup", content)
        retain_backups(output_path, retention_days, keep_newest)
    finally:
        if session:
            logout(opener, base_url, session)


if __name__ == "__main__":
    try:
        main()
    except Exception as error:
        print(f"ERROR: {error}", file=sys.stderr)
        sys.exit(1)
