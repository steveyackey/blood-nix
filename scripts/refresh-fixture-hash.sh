#!/usr/bin/env bash
# Recompute `pkgCacheHash` of tests/fixtures/deps in nix/checks.nix.
#
# The fixture pins its dependency to one commit, but the fetched cache also
# holds receipts whose names depend on the compiler, so a new Blood can need a
# new hash. What was fetched is still verified against the BLAKE3 hash in the
# fixture's package.lock, by `blood pkg fetch` and again by the offline build.
#
# usage: scripts/refresh-fixture-hash.sh   (from the blood-nix checkout root)
set -euo pipefail

file=nix/checks.nix
fake=sha256-AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=
sri='sha256-[A-Za-z0-9+/]{43}='

die() {
  printf 'refresh-fixture-hash: %s\n' "$1" >&2
  exit 1
}

[ -f "$file" ] || die "$file not found; run from the blood-nix checkout root"
old=$(sed -nE "s|^ *pkgCacheHash = \"($sri)\";\$|\1|p" "$file")
[[ "$old" =~ ^$sri$ ]] || die "expected exactly one pkgCacheHash in $file"

set_hash() { sed -i.bak -E "s|(pkgCacheHash = \")$sri\"|\1$1\"|" "$file" && rm -f "$file.bak"; }
log=$(mktemp)
# Whatever goes wrong, leave the hash that was there.
trap 'rc=$?; rm -f "$log"; [ "$rc" -eq 0 ] || set_hash "$old"' EXIT

# Build with a wrong hash, so that Nix fetches again instead of finding the old
# output in a store or a binary cache, and reports the hash of what it got.
set_hash "$fake"
system=$(nix eval --impure --raw --expr builtins.currentSystem)
if nix build --no-link -L ".#checks.$system.deps-offline.pkgCache" 2>"$log"; then
  die "the build with a fake hash succeeded"
fi
new=$(sed -nE "s|^ *got: +($sri)\$|\1|p" "$log")
if ! [[ "$new" =~ ^$sri$ ]]; then
  cat "$log" >&2
  die "Nix did not report a hash"
fi

set_hash "$new"
if [ "$new" = "$old" ]; then
  echo "fixture hash unchanged: $old"
else
  echo "fixture hash: $old -> $new"
fi
