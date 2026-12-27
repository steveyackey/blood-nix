# A light, version-independent pointer skill: it only tells agents to
# scaffold with `nix flake init -t github:steveyackey/blood-nix` and then use
# the project dev shell (which links the full, version-matched Blood skill).
# Install it globally (home-manager `programs.*.skills.blood-scaffold` or a
# symlink) because it is needed before a project exists.
{ lib, runCommand }:
let
  src = ../skills/blood-scaffold;
in
runCommand "blood-scaffold-skill"
  {
    pname = "blood-scaffold-skill";
    version = "1";
    passthru = {
      inherit src;
      skillDir = "${placeholder "out"}/share/skills/blood-scaffold/blood-scaffold";
      skillsDir = "${placeholder "out"}/share/skills/blood-scaffold";
    };
    meta = {
      description = "Light agent skill that scaffolds Blood projects with the blood-nix flake template";
      homepage = "https://github.com/steveyackey/blood-nix";
      license = lib.licenses.mit;
      platforms = lib.platforms.all;
    };
  }
  ''
    skill=$out/share/skills/blood-scaffold/blood-scaffold
    mkdir -p "$skill"
    cp -RL ${src}/. "$skill/"
    chmod -R u+rwX "$skill"
    test -s "$skill/SKILL.md"
    grep -Fxq 'name: blood-scaffold' "$skill/SKILL.md"
    grep -Fq 'nix flake init -t github:steveyackey/blood-nix' "$skill/SKILL.md"
    grep -Fq 'blood-upgrade' "$skill/SKILL.md"
  ''
