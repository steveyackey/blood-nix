# The agent skill shipped inside the Blood release archive: a version-matched
# pointer to `blood guide` plus the offline references/examples. There is no
# released Blood verb that emits the skill (upstream generates it at release
# staging; 0.0.26+ also adds references/packages.md and share/guide cards), so
# we ship the version-matched archive copy as-is and offer a Nix-tweaked copy
# whose install section tells agents to use the flake/dev shell instead of the
# curl installer and `blood update`.
#
# Layout follows nixpkgs' installAgentSkills convention (2026):
#   $out/share/skills/blood/blood/SKILL.md
# and passthru.skillDir points at that directory, so home-manager's
# `programs.{claude-code,codex,opencode}.skills.blood = "${pkg}/share/skills/blood/blood";`
# and `environment.pathsToLink = [ "/share/skills" ]` both work.
{
  lib,
  runCommand,
  writeShellApplication,
  coreutils,
  gawk,
  gnused,
  gnugrep,
  toolchain,
  version,
}:
let
  src = "${toolchain}/libexec/blood/share/skill";
  skillRel = "share/skills/blood/blood";
  passthruFor = out: {
    inherit src version;
    skillDir = "${out}/${skillRel}";
    skillsDir = "${out}/share/skills/blood";
  };

  blood-skill =
    runCommand "blood-skill-${version}"
      {
        pname = "blood-skill";
        inherit version;
        passthru = passthruFor (placeholder "out");
        meta = {
          description = "Agent skill for the Blood language (upstream release, version-matched)";
          homepage = "https://github.com/anomalyco/blood";
          license = lib.licenses.mit;
          platforms = lib.platforms.all;
        };
      }
      ''
        skill=$out/${skillRel}
        mkdir -p "$skill"
        cp -RL ${src}/. "$skill/"
        chmod -R u+rwX "$skill"
        test -s "$skill/SKILL.md"
        test "$(cat "$skill/.version")" = "${version}"
        grep -Fxq 'name: blood' "$skill/SKILL.md"
        # Newer releases (0.0.26+) ship the generated first-party package catalog.
        if [ -f ${src}/references/packages.md ]; then
          test -s "$skill/references/packages.md"
          grep -Fq '# First-party packages' "$skill/references/packages.md"
          grep -Fq 'blood pkg add' "$skill/references/packages.md"
          grep -Fq 'references/packages.md' "$skill/SKILL.md"
        fi
        diff -r "$skill" ${src}
      '';

  # Same skill, but the upstream `## Install` section (curl installer,
  # `blood update`, `blood toolchain`) is replaced by Nix instructions. The
  # generated `guide-std` block and `.version` stay untouched so the drift
  # check against `blood guide std` still applies.
  blood-skill-nix =
    runCommand "blood-skill-nix-${version}"
      {
        pname = "blood-skill-nix";
        inherit version;
        nativeBuildInputs = [
          gawk
          gnused
          gnugrep
        ];
        passthru = passthruFor (placeholder "out");
        meta = {
          description = "Agent skill for the Blood language, with Nix-specific install instructions";
          homepage = "https://github.com/anomalyco/blood";
          license = lib.licenses.mit;
          platforms = lib.platforms.all;
        };
      }
      ''
        skill=$out/${skillRel}
        mkdir -p "$skill"
        cp -RL ${blood-skill}/${skillRel}/. "$skill/"
        chmod -R u+rwX "$skill"

        awk '
          /^## Install$/ {
            print "## Install (Nix)"
            print ""
            print "`blood` comes from Nix on PATH (`nix develop` in this project). Do not run the"
            print "upstream installer, `blood update`, or `blood toolchain install`; update the flake"
            print "input and run `nix flake update` instead. The dev shell links this skill at"
            print "`.claude/skills/blood` and `.agents/skills/blood`."
            print ""
            skip = 1
            next
          }
          skip && /^## Where to read next$/ { skip = 0 }
          !skip { print }
        ' "$skill/SKILL.md" > "$skill/SKILL.md.new"
        mv "$skill/SKILL.md.new" "$skill/SKILL.md"

        grep -Fq '<!-- BEGIN GENERATED: guide-std -->' "$skill/SKILL.md"
        grep -Fq '<!-- END GENERATED: guide-std -->' "$skill/SKILL.md"
        test "$(cat "$skill/.version")" = "${version}"
        if [ -f ${src}/references/packages.md ]; then
          test -s "$skill/references/packages.md"
          grep -Fq 'references/packages.md' "$skill/SKILL.md"
        fi
      '';

  # Idempotently link (or copy) the skill into a project's agent skill dirs.
  # Claude Code reads .claude/skills, Codex reads .agents/skills, opencode
  # reads both (plus its own). Existing hand-written skills and unrelated
  # symlinks are never replaced; only absent, broken, managed, or previously
  # Nix-linked skills are touched.
  blood-skill-install = writeShellApplication {
    name = "blood-skill-install";
    runtimeInputs = [ coreutils ];
    text = ''
      set -euo pipefail
      skill="''${BLOOD_SKILL_DIR:-${blood-skill-nix}/${skillRel}}"
      root=""
      mode=symlink
      while [ $# -gt 0 ]; do
        case "$1" in
          --root)
            root="$2"
            shift 2
            ;;
          --copy)
            mode=copy
            shift
            ;;
          -h | --help)
            echo "usage: blood-skill-install [--root DIR] [--copy]" >&2
            exit 0
            ;;
          *)
            echo "blood-skill-install: unknown argument: $1" >&2
            exit 2
            ;;
        esac
      done
      if [ -z "$root" ]; then
        root="$(git rev-parse --show-toplevel 2>/dev/null || true)"
        if [ -z "$root" ] && [ -f package.blood ]; then
          root="$PWD"
        fi
      fi
      if [ -z "$root" ]; then
        echo "blood-skill-install: not in a project (no git root or package.blood); skipping" >&2
        exit 0
      fi
      is_managed_link() {
        case "$1" in
          /nix/store/*blood-skill-nix* | /nix/store/*blood-skill-*) return 0 ;;
          *) return 1 ;;
        esac
      }
      for rel in .claude/skills .agents/skills; do
        dest="$root/$rel/blood"
        if [ "$mode" = symlink ]; then
          if [ -L "$dest" ]; then
            cur="$(readlink "$dest" || true)"
            if [ "$cur" = "$skill" ]; then
              continue
            fi
            if ! is_managed_link "$cur"; then
              echo "blood-skill-install: keeping existing symlink $dest -> $cur" >&2
              continue
            fi
          elif [ -e "$dest" ]; then
            echo "blood-skill-install: keeping existing non-symlink $dest" >&2
            continue
          fi
          mkdir -p "$root/$rel"
          tmp="$dest.tmp.$$"
          rm -f "$tmp"
          ln -s "$skill" "$tmp"
          # -T: $dest may be a link to a live folder, which mv would move into.
          mv -fT "$tmp" "$dest"
        else
          if [ -L "$dest" ]; then
            cur="$(readlink "$dest" || true)"
            if ! is_managed_link "$cur"; then
              echo "blood-skill-install: keeping existing symlink $dest -> $cur" >&2
              continue
            fi
          elif [ -e "$dest" ] && [ ! -f "$dest/.blood-skill-managed" ]; then
            echo "blood-skill-install: keeping existing $dest" >&2
            continue
          fi
          mkdir -p "$root/$rel"
          if [ -f "$dest/.blood-skill-managed" ] && diff -rq "$skill" "$dest" >/dev/null 2>&1; then
            continue
          fi
          rm -rf "$dest"
          cp -RL "$skill" "$dest"
          chmod -R u+rwX "$dest"
          touch "$dest/.blood-skill-managed"
        fi
      done
    '';
  };
in
{
  inherit
    blood-skill
    blood-skill-nix
    blood-skill-install
    ;
}
