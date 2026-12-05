#!/usr/bin/env python3

import http.cookiejar
import json
import os
import re
import ssl
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request
from datetime import datetime, timezone
from pathlib import Path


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


def http_request(opener, url, method="GET", data=None, csrf_token=None, timeout=300):
    headers = {}
    if data is not None:
        headers["Content-Type"] = "application/json"
    if csrf_token:
        headers["X-CSRF-Token"] = csrf_token
    request = urllib.request.Request(url, data=data, headers=headers, method=method)
    try:
        return opener.open(request, timeout=timeout)
    except urllib.error.HTTPError as error:
        raise RuntimeError(f"UniFi request failed with HTTP {error.code}") from None
    except urllib.error.URLError as error:
        raise RuntimeError(f"Could not connect to UniFi console: {error.reason}") from None


def save_backup(directory, filename, content, content_type, content_length):
    if content_type in ("text/html", "application/json") or len(content) < 1024:
        raise RuntimeError("UniFi returned an invalid or incomplete backup")
    if content_length.isdigit() and int(content_length) != len(content):
        raise RuntimeError("UniFi backup download was incomplete")

    target = directory / filename
    with tempfile.NamedTemporaryFile(dir=directory, prefix=".backup-", suffix=".partial", delete=False) as partial:
        partial_path = Path(partial.name)
        partial.write(content)
        partial.flush()
        os.fsync(partial.fileno())
    partial_path.replace(target)
    print(f"Saved {target.name} ({len(content)} bytes)")


def network_backup(opener, base_url, csrf_token, site, directory, filename):
    payload = json.dumps({"cmd": "backup", "days": "0"}).encode()
    with http_request(
        opener,
        f"{base_url}/proxy/network/api/s/{site}/cmd/backup",
        method="POST",
        data=payload,
        csrf_token=csrf_token,
        timeout=30,
    ) as response:
        csrf_token = response.headers.get("X-CSRF-Token", csrf_token)
        result = json.loads(response.read())

    try:
        download_path = result["data"][0]["url"]
    except (KeyError, IndexError, TypeError):
        raise RuntimeError("UniFi Network backup request returned no download path") from None
    if not isinstance(download_path, str) or not download_path:
        raise RuntimeError("UniFi Network backup request returned no download path")

    parts = urllib.parse.urlsplit(download_path)
    if parts.scheme or parts.netloc or ".." in parts.path.split("/") or "\\" in download_path:
        raise RuntimeError("UniFi returned an invalid Network backup download path")
    if download_path.startswith("/proxy/"):
        download_url = f"{base_url}{download_path}"
    elif download_path.startswith("/"):
        download_url = f"{base_url}/proxy/network{download_path}"
    else:
        download_url = f"{base_url}/proxy/network/{download_path}"

    with http_request(opener, download_url, csrf_token=csrf_token) as response:
        content = response.read()
        save_backup(
            directory,
            filename,
            content,
            response.headers.get("Content-Type", "").split(";", 1)[0].lower(),
            response.headers.get("Content-Length", ""),
        )
    return csrf_token


def system_backup(opener, base_url, csrf_token, directory, filename):
    with http_request(opener, f"{base_url}/api/backup/download", csrf_token=csrf_token) as response:
        content = response.read()
        save_backup(
            directory,
            filename,
            content,
            response.headers.get("Content-Type", "").split(";", 1)[0].lower(),
            response.headers.get("Content-Length", ""),
        )


def retain_backups(directory, retention_days, keep_newest):
    for pattern in ("network-*.unf", "system-*.unifi"):
        backups = sorted(directory.glob(pattern), key=lambda item: item.stat().st_mtime, reverse=True)
        protected = set(backups[:keep_newest])
        cutoff = time.time() - retention_days * 86400
        for backup in backups:
            if backup not in protected and backup.stat().st_mtime < cutoff:
                backup.unlink()


def main():
    if len(sys.argv) != 4:
        raise RuntimeError("Expected arguments: device-values.json secrets-directory backup-directory")
    values_path, secrets_path, output_path = map(Path, sys.argv[1:])
    values = json.loads(values_path.read_text())
    secret_dir = secrets_path
    backup_dir = output_path

    host = required_value(values, "host")
    username = read_secret(secret_dir, "username")
    password = read_secret(secret_dir, "password")
    site = values.get("site", "default")
    retention_days = int(values.get("retentionDays", 30))
    keep_newest = int(values.get("keepNewest", 3))

    if "/" in host or ":" in host:
        raise RuntimeError("Invalid UniFi host")
    if not re.fullmatch(r"[A-Za-z0-9_-]+", site):
        raise RuntimeError("Invalid UniFi site name")
    if retention_days < 0 or keep_newest < 1:
        raise RuntimeError("Retention days must be nonnegative and at least one backup must be retained")

    cookies = http.cookiejar.CookieJar()
    tls_context = ssl.create_default_context() if values.get("verifyTls", False) else ssl._create_unverified_context()
    opener = urllib.request.build_opener(
        urllib.request.HTTPCookieProcessor(cookies),
        urllib.request.HTTPSHandler(context=tls_context),
    )
    base_url = f"https://{host}"
    login_data = json.dumps({"username": username, "password": password}).encode()

    with http_request(opener, f"{base_url}/api/auth/login", method="POST", data=login_data, timeout=30) as response:
        csrf_token = response.headers.get("X-CSRF-Token", "")
    if not csrf_token:
        csrf_token = next((cookie.value for cookie in cookies if cookie.name == "csrf_token"), "")
    if not csrf_token:
        raise RuntimeError("UniFi login returned no CSRF token; use a local account without 2FA")

    backup_dir.mkdir(parents=True, exist_ok=True)
    timestamp = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%SZ")
    errors = []
    try:
        try:
            csrf_token = network_backup(
                opener,
                base_url,
                csrf_token,
                site,
                backup_dir,
                f"network-{timestamp}.unf",
            )
        except (RuntimeError, ValueError) as error:
            errors.append(f"Network backup failed: {error}")

        try:
            system_backup(
                opener,
                base_url,
                csrf_token,
                backup_dir,
                f"system-{timestamp}.unifi",
            )
        except RuntimeError as error:
            errors.append(f"System backup failed: {error}")
    finally:
        try:
            http_request(opener, f"{base_url}/api/auth/logout", method="POST", csrf_token=csrf_token, timeout=15).close()
        except RuntimeError:
            pass

    retain_backups(backup_dir, retention_days, keep_newest)
    if errors:
        raise RuntimeError("; ".join(errors))


if __name__ == "__main__":
    try:
        main()
    except Exception as error:
        print(f"ERROR: {error}", file=sys.stderr)
        sys.exit(1)
