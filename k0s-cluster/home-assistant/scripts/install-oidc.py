import hashlib, io, os, tempfile, urllib.request, zipfile
from pathlib import Path

# https://github.com/christiaangoossens/hass-oidc-auth/releases
version = "1.4.0"
digest = "b0d27b8128ccc9bdca9f0962fd5fa44c5c790c34fa6c01851b73a8ac4b43a0fb"
component = Path("/config/custom_components/auth_oidc")
stamp = component / ".release"
if not (component / "manifest.json").exists() or not stamp.exists() or stamp.read_text() != digest:
    url = f"https://github.com/christiaangoossens/hass-oidc-auth/releases/download/v{version}/hass-oidc-auth.zip"
    with urllib.request.urlopen(url, timeout=60) as response:
        data = response.read()
    if hashlib.sha256(data).hexdigest() != digest:
        raise SystemExit("Unexpected hass-oidc-auth checksum")
    component.parent.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir=component.parent) as tmp:
        staged = Path(tmp) / "auth_oidc"
        with zipfile.ZipFile(io.BytesIO(data)) as archive:
            archive.extractall(staged)
        (staged / ".release").write_text(digest)
        if component.exists():
            component.rename(Path(tmp) / "previous")
        staged.rename(component)

config = Path("/config/auth_oidc.yaml")
desired = os.environ["OIDC_CONFIG"].replace("DOMAIN_HOME", os.environ["DOMAIN_HOME"])
if not config.exists() or config.read_text() != desired:
    config.write_text(desired)
