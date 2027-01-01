#!/usr/bin/env bash
# Recompute `pkgCacheHash` of tests/fixtures/{deps,workspace} in nix/checks.nix.
#
# The fixture pins its dependency to one commit, but the fetched cache also
# holds receipts whose names depend on the compiler, so a new Blood can need a
# new hash. `blood pkg fetch` still checks the packages against the fixture's
# package.lock, and package.blood pins them to one git commit.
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
# Whatever goes wrong, a signal included, leave the hash that was there.
done=0
trap 'rm -f "$log"; [ "$done" = 1 ] || set_hash "$old"' EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

# Build with a wrong hash, so that Nix fetches again instead of finding the old
# output in a store or a binary cache, and reports the hash of what it got.
set_hash "$fake"
system=$(nix eval --impure --raw --expr builtins.currentSystem)
cache=".#checks.$system.deps-offline.pkgCache"
if nix build --no-link -L "$cache" 2>"$log"; then
  die "the build with a fake hash succeeded"
fi
# Only the hash reported for the fake one; another download may mismatch too.
new=$(sed -nE "/^ *specified: +${fake//+/\\+}\$/{n;s|^ *got: +($sri)\$|\1|p;}" "$log")
if ! [[ "$new" =~ ^$sri$ ]]; then
  cat "$log" >&2
  die "Nix did not report a hash"
fi

set_hash "$new"
nix build --no-link -L "$cache" ".#checks.$system.workspace.pkgCache" || die "the build with the new hash failed"
done=1
if [ "$new" = "$old" ]; then
  echo "fixture hash unchanged: $old"
else
  echo "fixture hash: $old -> $new"
fi
