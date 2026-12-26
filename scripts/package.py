#!/usr/bin/env python3
"""Build the two portable release ZIPs and SHA-256 sidecars. No dependencies."""
import argparse
import hashlib
import json
import re
from pathlib import Path
from zipfile import ZipFile, ZIP_DEFLATED

ROOT = Path(__file__).resolve().parents[1]
VERSION = (ROOT / "VERSION").read_text(encoding="utf-8").strip()
REPO_RE = re.compile(r"[A-Za-z0-9][A-Za-z0-9-]{0,38}/[A-Za-z0-9_.-]{1,100}")
VERSION_RE = re.compile(r"(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)")
# Only known runtime files are distributed, never local logs, development tests or credentials.
COMMON = ("Updater.ps1", "Update-Tray.ps1", "Background.ps1", "Music-App.ps1")
CORE = ("Relay.ps1", "Relay-Tray.ps1", "Pairing.ps1", "Apple-UI.ps1", "Art-Bridge.ps1",
        "Window-Bridge.ps1", "Firewall.ps1", "Relay.ico")
WEB = ("app.css", "app.js", "index.html", "icon.png", "manifest.webmanifest")
DIAG = {"EN": ("Diagnostics.cmd", "Startup-Diagnostics.cmd"),
        "PL": ("Diagnostyka.cmd", "Diagnostyka-Startu.cmd")}

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--repository", required=True, help="GitHub owner/repository for public updates")
    parser.add_argument("--out", default=str(ROOT / "dist"))
    args = parser.parse_args()
    if not REPO_RE.fullmatch(args.repository) or not VERSION_RE.fullmatch(VERSION):
        raise SystemExit("Invalid repository or VERSION")
    output = Path(args.out).resolve()
    output.mkdir(parents=True, exist_ok=True)
    for lang in ("EN", "PL"):
        src = ROOT / "src" / lang.lower()
        name = f"Relay-Music-v{VERSION}-{lang}.zip"
        target = output / name
        config = {"version": VERSION, "language": lang, "repository": args.repository}
        with ZipFile(target, "w", ZIP_DEFLATED, compresslevel=9) as z:
            starter = (ROOT / "common" / "Start-Relay.cmd").read_text(encoding="utf-8")
            z.writestr("Relay-Music/Start-Relay.cmd", starter.replace("\n", "\r\n"))
            launcher = ROOT / "build" / f"Relay-Music-{lang}.exe"
            if not launcher.is_file() or launcher.read_bytes()[:2] != b"MZ":
                raise SystemExit("Build the Windows GUI launchers first: scripts/build-launcher.ps1")
            z.write(launcher, "Relay-Music/app/Relay Music.exe")
            for filename in CORE + DIAG[lang]:
                z.write(src / filename, "Relay-Music/app/" + filename)
            for filename in COMMON:
                z.write(ROOT / "common" / filename, "Relay-Music/app/" + filename)
            for filename in WEB:
                path = src / "web" / filename
                if filename == "index.html":
                    text = re.sub(r"\?v=[0-9.]+", f"?v={VERSION}", path.read_text(encoding="utf-8"))
                    z.writestr("Relay-Music/app/web/index.html", text.encode("utf-8"))
                else:
                    z.write(path, "Relay-Music/app/web/" + filename)
            z.writestr("Relay-Music/app/release.json", json.dumps(config, separators=(",", ":")))
            z.write(ROOT / "LICENSE", "Relay-Music/app/LICENSE")
        with ZipFile(target) as z:
            assert z.testzip() is None
            assert len(z.namelist()) == len(set(z.namelist()))
            assert json.loads(z.read("Relay-Music/app/release.json")) == config
            assert not any("pairing.key" in n or ".log" in n or "pairing-sessions" in n for n in z.namelist())
        digest = hashlib.sha256(target.read_bytes()).hexdigest()
        (output / (name + ".sha256")).write_text(f"{digest}  {name}\n", encoding="ascii")
        print(f"{target.name}  {target.stat().st_size} bytes  sha256={digest}")

if __name__ == "__main__":
    main()
