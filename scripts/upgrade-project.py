#!/usr/bin/env python3
"""Run Blood's documented release-upgrade steps in this project.

usage: blood-upgrade [--from X.Y.Z] [--to X.Y.Z] [--dry-run] [--allow-dirty]
                     [--skip-verify] [--no-lint-fix]

Follows the Upgrade sections of Blood's release notes / docs/guide/upgrading.md
using the compiler on PATH (the version pinned by the project's flake):

  1. blood pkg update            (rewrite package.lock when the project has one)
  2. blood rewrite --to TO --from FROM [--apply]   (bundled migration rules)
  3. blood lint --fix            (mechanical lint fixes; skipped in dry-run)
  4. blood check                 (verification; skip with --skip-verify)

The previous version (FROM) is inferred from, in order: --from, the project's
.blood-nix-version state file, the previous flake.lock in git HEAD (looking up
nix/blood-release.json at that blood-nix revision), a `toolchain: "X.Y.Z"` pin
in package.blood/workspace.blood, or refs/tags/vX.Y.Z in package.lock. If none
is found the project is assumed to already be at TO (pass --from explicitly to
migrate code written for an older Blood).
"""
import argparse
import json
import os
import re
import shutil
import subprocess
import sys
import urllib.request
from pathlib import Path

STATE_FILE = ".blood-nix-version"


def run(cmd, cwd, capture=False, check=True, env=None):
    if not capture:
        print("+", " ".join(cmd), flush=True)
    res = subprocess.run(cmd, cwd=cwd, capture_output=capture, text=True, env=env)
    if check and res.returncode != 0:
        if capture:
            sys.stderr.write(res.stderr or res.stdout or "")
        sys.exit(res.returncode)
    return res


def semver_key(version):
    return tuple(int(x) for x in version.split("."))


def find_project_root():
    cur = Path.cwd().resolve()
    for p in [cur, *cur.parents]:
        if (p / "package.blood").is_file() or (p / "workspace.blood").is_file():
            return p
    sys.exit("blood-upgrade: no package.blood or workspace.blood found in this directory or its parents")


def blood_version(blood):
    out = run([blood, "--version"], cwd=None, capture=True).stdout
    m = re.search(r"blood\s+(\d+\.\d+\.\d+)", out)
    if not m:
        sys.exit(f"blood-upgrade: could not parse version from `blood --version`: {out!r}")
    return m.group(1)


def from_old_flake_lock(root):
    """Previous Blood version from the committed flake.lock's blood-nix input."""
    try:
        top = run(["git", "rev-parse", "--show-toplevel"], cwd=root, capture=True, check=False)
        if top.returncode != 0:
            return None
        rel = root / "flake.lock"
        lock_rel = rel.relative_to(Path(top.stdout.strip()))
        shown = run(["git", "show", f"HEAD:{lock_rel}"], cwd=root, capture=True, check=False)
        if shown.returncode != 0:
            return None
        lock = json.loads(shown.stdout)
        nodes = lock.get("nodes", {})
        key = lock.get("root", {}).get("inputs", {}).get("blood-nix")
        if key is None:
            return None
        node = nodes.get(key if isinstance(key, str) else key[0], {})
        locked = node.get("locked", {})
        rev = locked.get("rev", "")
        if locked.get("type") != "github" or not re.fullmatch(r"[0-9a-f]{40}", rev):
            return None
        owner, repo = locked.get("owner"), locked.get("repo")
        if not owner or not repo:
            return None
        url = f"https://raw.githubusercontent.com/{owner}/{repo}/{rev}/nix/blood-release.json"
        with urllib.request.urlopen(url, timeout=15) as r:
            release = json.loads(r.read().decode())
        v = release.get("version")
        return v if re.fullmatch(r"\d+\.\d+\.\d+", v or "") else None
    except Exception:
        return None


def infer_from(root):
    state = root / STATE_FILE
    if state.is_file():
        v = state.read_text().strip()
        if re.fullmatch(r"\d+\.\d+\.\d+", v):
            return v, str(state)
    v = from_old_flake_lock(root)
    if v:
        return v, "previous flake.lock in git HEAD"
    for name in ("workspace.blood", "package.blood"):
        f = root / name
        if f.is_file():
            m = re.search(r'toolchain\s*:\s*"(\d+\.\d+\.\d+)"', f.read_text())
            if m:
                return m.group(1), f"{name} toolchain pin"
    for lock in sorted(root.glob("**/package.lock")):
        if any(part.startswith(".") for part in lock.relative_to(root).parts):
            continue
        m = re.search(r"refs/tags/v(\d+\.\d+\.\d+)", lock.read_text())
        if m:
            return m.group(1), f"{lock.relative_to(root)} dependency ref"
    return None, None


def main(argv):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--from", dest="from_version", metavar="X.Y.Z", help="version the project was written for")
    ap.add_argument("--to", dest="to_version", metavar="X.Y.Z", help="target version (default: compiler on PATH)")
    ap.add_argument("--dry-run", action="store_true", help="preview only; change no files")
    ap.add_argument("--allow-dirty", action="store_true", help="allow applying with uncommitted changes")
    ap.add_argument("--skip-verify", action="store_true", help="do not run `blood check` at the end")
    ap.add_argument("--no-lint-fix", action="store_true", help="do not run `blood lint --fix`")
    ap.add_argument("--no-state", action="store_true", help=f"do not write {STATE_FILE}")
    args = ap.parse_args(argv)

    blood = shutil.which("blood")
    if not blood:
        sys.exit("blood-upgrade: `blood` is not on PATH (run inside `nix develop`)")

    root = find_project_root()
    os.chdir(root)

    to_v = args.to_version or blood_version(blood)
    if not re.fullmatch(r"\d+\.\d+\.\d+", to_v):
        sys.exit(f"blood-upgrade: not a version: {to_v}")
    if args.from_version:
        from_v, source = args.from_version, "--from"
    else:
        from_v, source = infer_from(root)
        if from_v is None:
            from_v, source = to_v, f"assumed current (compiler is {to_v})"

    print(f"blood-upgrade: {from_v} -> {to_v} ({source})")
    migrations = os.environ.get("BLOOD_MIGRATIONS_DIR")
    if migrations and Path(migrations).is_dir():
        print(f"blood-upgrade: release notes: {migrations}/UPGRADE.md, {migrations}/api-diff.txt")
    if args.dry_run:
        print("blood-upgrade: dry run (no files will be changed)")

    in_git = run(["git", "rev-parse", "--is-inside-work-tree"], cwd=root, capture=True, check=False)
    dirty = in_git.returncode == 0 and bool(
        run(["git", "status", "--porcelain"], cwd=root, capture=True, check=False).stdout.strip()
    )
    if dirty and not args.dry_run and not args.allow_dirty:
        sys.exit(
            "blood-upgrade: working tree has uncommitted changes; commit/stash them or pass --allow-dirty"
        )

    locks = [
        p
        for p in root.glob("**/package.lock")
        if not any(part.startswith(".") for part in p.relative_to(root).parts)
    ]
    if locks:
        cmd = [blood, "pkg", "update"] + (["--dry-run"] if args.dry_run else [])
        run(cmd, cwd=root)
    else:
        print("blood-upgrade: no package.lock; skipping `blood pkg update`")

    if from_v == to_v:
        print(f"blood-upgrade: already at {to_v}; no migration rules to run")
    elif semver_key(from_v) > semver_key(to_v):
        print(f"blood-upgrade: refusing to downgrade migration ({from_v} > {to_v})")
    else:
        preview = [blood, "rewrite", "--to", to_v, "--from", from_v]
        run(preview, cwd=root)
        if not args.dry_run:
            run([*preview, "--apply", "--allow-dirty"], cwd=root)

    if not args.no_lint_fix:
        lint = [blood, "lint", "--fix"] + (["--dry-run"] if args.dry_run else [])
        res = run(lint, cwd=root, check=False)
        if res.returncode != 0:
            print("blood-upgrade: warning: `blood lint --fix` reported findings (review them)", file=sys.stderr)

    if args.dry_run:
        print("blood-upgrade: preview complete; rerun without --dry-run to apply")
        return

    if not args.skip_verify:
        run([blood, "check"], cwd=root)
        print("blood-upgrade: next run `blood test` and `blood lint` (and `nix flake check -L` for Nix)")

    if not args.no_state:
        (root / STATE_FILE).write_text(to_v + "\n", encoding="utf-8")
        print(f"blood-upgrade: done ({from_v} -> {to_v}); recorded {STATE_FILE}")
    else:
        print(f"blood-upgrade: done ({from_v} -> {to_v})")


if __name__ == "__main__":
    main(sys.argv[1:])
