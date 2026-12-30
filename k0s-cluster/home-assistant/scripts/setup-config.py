"""Install pinned integrations and render the repo-managed HA files on the PVC."""

import hashlib
import io
import json
import os
import tempfile
import urllib.request
import zipfile
from pathlib import Path

config = Path("/config")


def install(domain, url, digest, folder="."):
    component = config / "custom_components" / domain
    stamp = component / ".release"
    if (component / "manifest.json").exists() and stamp.exists() and stamp.read_text() == digest:
        return

    print(f"Installing {domain}", flush=True)
    with urllib.request.urlopen(url, timeout=60) as response:
        data = response.read()
    if hashlib.sha256(data).hexdigest() != digest:
        raise SystemExit(f"Unexpected {domain} checksum")

    component.parent.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir=component.parent) as tmp:
        with zipfile.ZipFile(io.BytesIO(data)) as archive:
            archive.extractall(Path(tmp) / "release")
        staged = Path(tmp) / "release" / folder
        (staged / ".release").write_text(digest)
        if component.exists():
            component.rename(Path(tmp) / "previous")
        staged.rename(component)


# https://github.com/christiaangoossens/hass-oidc-auth/releases
install(
    "auth_oidc",
    "https://github.com/christiaangoossens/hass-oidc-auth/releases/download/v1.4.0/hass-oidc-auth.zip",
    "b0d27b8128ccc9bdca9f0962fd5fa44c5c790c34fa6c01851b73a8ac4b43a0fb",
)

# https://github.com/blakeblackshear/frigate-hass-integration/releases
version = "5.16.0"
install(
    "frigate",
    f"https://codeload.github.com/blakeblackshear/frigate-hass-integration/zip/refs/tags/v{version}",
    "5c7ffb0bd46e9e25b7e4923105f36505e6430c0b421bc077b68a23478ec7e7c4",
    f"frigate-hass-integration-{version}/custom_components/frigate",
)

for name in ("auth_oidc", "homelab_automations", "dashboard-layout", "core", "dashboards"):
    path = config / f"{name}.yaml"
    desired = os.environ[name.upper().replace("-", "_")].replace("DOMAIN_HOME", os.environ["DOMAIN_HOME"])
    # HA loads stored settings before YAML. Preserve a location set in the UI.
    stored = config / ".storage/core.config"
    if name == "core" and stored.exists():
        settings = json.loads(stored.read_text())["data"]
        if all(settings.get(key) is not None for key in ("latitude", "longitude")):
            desired = "".join(line for line in desired.splitlines(keepends=True)
                              if not line.startswith(("latitude:", "longitude:", "elevation:")))
    if not path.exists() or path.read_text() != desired:
        path.write_text(desired)
