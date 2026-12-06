#!/usr/bin/env python3

import json
import ssl
import sys
import urllib.error
import urllib.parse
import urllib.request
from datetime import datetime, timedelta, timezone
from pathlib import Path


API = "https://kubernetes.default.svc"
SERVICE_ACCOUNT = Path("/var/run/secrets/kubernetes.io/serviceaccount")


def list_all(path):
    token = (SERVICE_ACCOUNT / "token").read_text().strip()
    ssl_context = ssl.create_default_context(cafile=str(SERVICE_ACCOUNT / "ca.crt"))
    items = []
    continuation = None
    while True:
        query = {"limit": "500"}
        if continuation:
            query["continue"] = continuation
        request = urllib.request.Request(
            f"{API}{path}?{urllib.parse.urlencode(query)}",
            headers={"Authorization": f"Bearer {token}"},
        )
        with urllib.request.urlopen(request, context=ssl_context, timeout=30) as response:
            result = json.load(response)
        items.extend(result.get("items", []))
        continuation = result.get("metadata", {}).get("continue")
        if not continuation:
            return items


def parse_time(value):
    return datetime.fromisoformat(value.replace("Z", "+00:00"))


def main():
    if len(sys.argv) != 4:
        raise RuntimeError("Expected arguments: device-values.json secrets-directory backup-directory")
    values = json.loads(Path(sys.argv[1]).read_text())
    storage_class = values.get("storageClass", "longhorn-nas-backup")
    recurring_job = values.get("recurringJob", "nas-backup")
    lookback_hours = int(values.get("failureLookbackHours", 48))
    if lookback_hours < 1:
        raise RuntimeError("failureLookbackHours must be positive")

    pvc_items = list_all("/api/v1/persistentvolumeclaims")
    pv_items = list_all("/api/v1/persistentvolumes")
    backup_items = list_all("/apis/longhorn.io/v1beta2/namespaces/longhorn-system/backups")

    pv_by_name = {item.get("metadata", {}).get("name"): item for item in pv_items}
    volume_to_pvc = {}
    for pvc in pvc_items:
        spec = pvc.get("spec", {})
        if spec.get("storageClassName") != storage_class or not spec.get("volumeName"):
            continue
        pv = pv_by_name.get(spec["volumeName"], {})
        csi = pv.get("spec", {}).get("csi", {})
        if csi.get("driver") != "driver.longhorn.io" or not csi.get("volumeHandle"):
            continue
        metadata = pvc.get("metadata", {})
        volume_to_pvc[csi["volumeHandle"]] = (
            metadata.get("namespace", "unknown"),
            metadata.get("name", "unknown"),
        )

    cutoff = datetime.now(timezone.utc) - timedelta(hours=lookback_hours)
    failures = set()
    for backup in backup_items:
        spec = backup.get("spec", {})
        if spec.get("labels", {}).get("RecurringJob") != recurring_job:
            continue
        volume = spec.get("volumeName")
        if volume not in volume_to_pvc or backup.get("status", {}).get("state", "").lower() != "error":
            continue
        created = backup.get("metadata", {}).get("creationTimestamp")
        if created and parse_time(created) >= cutoff:
            failures.add(volume_to_pvc[volume])

    if failures:
        names = ", ".join(f"{namespace}/{pvc}" for namespace, pvc in sorted(failures))
        raise RuntimeError(f"Recent Longhorn backup failure(s) for PVC(s): {names}")

    print(f"No Longhorn PVC backup failures in the last {lookback_hours} hours.")


if __name__ == "__main__":
    try:
        main()
    except (KeyError, OSError, ValueError, urllib.error.URLError, json.JSONDecodeError) as error:
        print(f"ERROR: Could not check Longhorn backup status: {error}", file=sys.stderr)
        sys.exit(1)
    except RuntimeError as error:
        print(f"ERROR: {error}", file=sys.stderr)
        sys.exit(1)
