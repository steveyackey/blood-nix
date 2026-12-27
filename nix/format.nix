# `nix fmt`: run nixfmt on the given files, or on every tracked Nix file when
# given none (or only flags such as `--check`). Works inside and outside a git
# checkout, unlike bare `nixfmt` (reads stdin) or `nixfmt-tree` (needs git).
{
  writeShellApplication,
  nixfmt,
  coreutils,
  findutils,
  gitMinimal,
}:
writeShellApplication {
  name = "blood-nix-fmt";
  runtimeInputs = [
    nixfmt
    coreutils
    findutils
    gitMinimal
  ];
  text = ''
    nixfmt_flags=()
    files=()
    for arg in "$@"; do
      case "$arg" in
        -*)
          nixfmt_flags+=("$arg")
          ;;
        *)
          files+=("$arg")
          ;;
      esac
    done

    if [ "''${#files[@]}" -eq 0 ] && git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
      mapfile -t files < <(git ls-files --cached --others --exclude-standard '*.nix')
    fi
    if [ "''${#files[@]}" -eq 0 ]; then
      mapfile -t files < <(
        find . -type f -name '*.nix' \
          -not -path './.git/*' \
          -not -path './.direnv/*' \
          -not -path './.devenv*' \
          -not -path './.claude/*' \
          -not -path './.agents/*' |
          sort
      )
    fi

    if [ "''${#files[@]}" -eq 0 ]; then
      echo "blood-nix-fmt: no Nix files to format" >&2
      exit 0
    fi
    exec nixfmt "''${nixfmt_flags[@]}" "''${files[@]}"
  '';
}
