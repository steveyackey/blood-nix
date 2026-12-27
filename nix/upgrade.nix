# `blood-upgrade` / `nix run .#upgrade`: run the Upgrade steps from Blood's
# release notes / changelog against the project in the current directory:
#   blood pkg update
#   blood rewrite --to TO --from FROM [--apply]
#   blood lint --fix
#   blood check
# Uses the compiler packaged by this flake (BLOOD_TOOLCHAIN=local).
{
  writeShellApplication,
  python3,
  gitMinimal,
  blood,
}:
let
  toolchain = blood.passthru.toolchain or blood;
  migrations = "${toolchain}/libexec/blood/share/migrations";
in
writeShellApplication {
  name = "blood-upgrade";
  runtimeInputs = [
    python3
    gitMinimal
    blood
  ];
  text = ''
    export BLOOD_MIGRATIONS_DIR=${migrations}
    export BLOOD_TOOLCHAIN=local
    exec python3 ${../scripts/upgrade-project.py} "$@"
  '';
}
