#!/usr/bin/env python3
"""Update or check nix/blood-release.json against a Blood GitHub release.

usage: update-blood [VERSION] [--check]

With no VERSION, follows the latest GitHub release redirect. Archive hashes
come from the release's SHA256SUMS.txt, are cross-checked against the GitHub
release API asset digests when available, and are stored as SRI strings under
`assets.<system>.hash`. `--check` writes nothing and exits 1 if the pin is out
of date. Writes are atomic (temp file + rename).

Set GH_TOKEN or GITHUB_TOKEN to authenticate the optional API digest check.
"""
import base64
import json
import os
import re
import subprocess
import sys
import tempfile
from pathlib import Path

REPO = "anomalyco/blood"
ASSETS = {
    "linux-x86_64": ("x86_64-linux", "linux-x86_64"),
    "linux-arm64": ("aarch64-linux", "linux-arm64"),
    "macos-arm64": ("aarch64-darwin", "macos-arm64"),
}


def die(msg: str) -> "NoReturn":
    print(f"update-blood: {msg}", file=sys.stderr)
    raise SystemExit(1)


def warn(msg: str) -> None:
    print(f"update-blood: warning: {msg}", file=sys.stderr)


def curl(url: str, headers: list[str] | None = None, show_url: bool = False) -> str:
    cmd = ["curl", "-fsSL"]
    for h in headers or []:
        cmd += ["-H", h]
    if show_url:
        cmd += ["-o", "/dev/null", "-w", "%{url_effective}"]
    cmd.append(url)
    out = subprocess.run(cmd, check=False, capture_output=True, text=True)
    if out.returncode != 0:
        die(f"failed to fetch {url}: {out.stderr.strip()}")
    return out.stdout


def latest_version() -> str:
    url = curl(f"https://github.com/{REPO}/releases/latest", show_url=True)
    tag = url.rstrip("/").rsplit("/", 1)[-1]
    return tag[1:] if tag.startswith("v") else tag


def parse_sums(text: str, version: str) -> dict[str, dict[str, str]]:
    sums: dict[str, str] = {}
    for raw in text.splitlines():
        line = raw.strip()
        if not line:
            continue
        m = re.match(r"^([0-9a-fA-F]{64})\s+\*?(\S+)$", line)
        if not m:
            die(f"malformed SHA256SUMS.txt line: {raw!r}")
        digest, name = m.group(1).lower(), m.group(2)
        if name in sums:
            die(f"duplicate SHA256SUMS.txt entry for {name}")
        sums[name] = digest

    assets = {}
    for host, (system, asset_host) in ASSETS.items():
        name = f"blood-{version}-{asset_host}.tar.gz"
        if name not in sums:
            die(f"{name} missing from SHA256SUMS.txt")
        sri = "sha256-" + base64.b64encode(bytes.fromhex(sums[name])).decode()
        assets[system] = {"host": host, "hash": sri}
    return assets


def check_github_digests(version: str, assets: dict[str, dict[str, str]]) -> None:
    """Cross-check SHA256SUMS.txt against the release API's asset digests.

    GitHub computes `digest` (`sha256:<hex>`) itself and exposes it when the
    asset was uploaded with one; older releases may omit it. An API failure or
    absent digest is a warning, not fatal (unauthenticated API is rate-limited);
    a present but different digest is fatal.
    """
    headers = ["Accept: application/vnd.github+json"]
    token = os.environ.get("GH_TOKEN") or os.environ.get("GITHUB_TOKEN")
    if token:
        headers.append(f"Authorization: Bearer {token}")
    try:
        release = json.loads(curl(f"https://api.github.com/repos/{REPO}/releases/tags/v{version}", headers=headers))
    except SystemExit:
        warn("could not read GitHub release API digests; relying on SHA256SUMS.txt + Nix fetch verification")
        return
    digests = {}
    for asset in release.get("assets", []):
        digest = asset.get("digest") or ""
        if digest.startswith("sha256:"):
            digests[asset.get("name", "")] = digest[len("sha256:") :].lower()
    if not digests:
        warn("GitHub release API has no asset digests; relying on SHA256SUMS.txt")
        return
    for system, entry in assets.items():
        name = f"blood-{version}-{entry['host']}.tar.gz"
        expected = digests.get(name)
        if expected is None:
            continue
        sri = entry["hash"]
        got = base64.b64decode(sri[len("sha256-") :]).hex()
        if got != expected:
            die(f"{name}: SHA256SUMS.txt says {got}, GitHub API digest says {expected}")


def render(doc: dict) -> str:
    return json.dumps(doc, indent=2) + "\n"


def atomic_write(path: Path, text: str) -> None:
    fd, tmp = tempfile.mkstemp(prefix=path.name + ".", suffix=".tmp", dir=path.parent)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            f.write(text)
            f.flush()
            os.fsync(f.fileno())
        os.replace(tmp, path)
    except BaseException:
        try:
            os.unlink(tmp)
        except FileNotFoundError:
            pass
        raise


def main(argv: list[str]) -> int:
    check = False
    version = None
    for arg in argv:
        if arg == "--check":
            check = True
        elif arg in ("-h", "--help"):
            print(__doc__.strip())
            return 0
        elif arg.startswith("-"):
            die(f"unknown option: {arg}")
        elif version is None:
            version = arg[1:] if arg.startswith("v") else arg
        else:
            die(f"unexpected argument: {arg}")

    path = Path.cwd() / "nix" / "blood-release.json"
    if not path.is_file():
        die(f"{path} not found; run from the blood-nix checkout root")

    version = version or latest_version()
    if not re.match(r"^\d+\.\d+\.\d+$", version):
        die(f"not a version: {version}")

    sums = curl(f"https://github.com/{REPO}/releases/download/v{version}/SHA256SUMS.txt")
    new = {"version": version, "assets": parse_sums(sums, version)}
    check_github_digests(version, new["assets"])

    current = json.loads(path.read_text())
    same = current == new
    if check:
        if same:
            print(f"up to date: {version}")
            return 0
        print(f"out of date: pinned {current.get('version')}, latest {version}")
        for system, entry in sorted(new["assets"].items()):
            old = current.get("assets", {}).get(system, {})
            if old.get("hash") != entry["hash"]:
                print(f"  {system}: {old.get('hash')} -> {entry['hash']}")
        return 1

    if same:
        print(f"already at {version}")
        return 0
    atomic_write(path, render(new))
    print(f"updated {path} -> {version}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
