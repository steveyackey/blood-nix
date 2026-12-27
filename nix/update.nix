# `nix run .#update -- [VERSION] [--check]` / `scripts/update-blood`.
# Rewrites nix/blood-release.json from a release's SHA256SUMS.txt.
{
  pkgs,
  writeShellApplication,
  curl,
  python3,
}:
writeShellApplication {
  name = "update-blood";
  runtimeInputs = [
    curl
    python3
  ];
  text = ''
    exec python3 ${../scripts/update-blood.py} "$@"
  '';
}
