{
  description = "A Blood workspace with a flake, a program, a library, tests and a dev shell";

  inputs = {
    blood-nix.url = "github:steveyackey/blood-nix";
    nixpkgs.follows = "blood-nix/nixpkgs";
  };

  outputs =
    {
      self,
      blood-nix,
      nixpkgs,
    }:
    let
      systems = builtins.attrNames blood-nix.packages;
      forEach = f: nixpkgs.lib.genAttrs systems (system: f nixpkgs.legacyPackages.${system} system);
    in
    {
      packages = forEach (
        pkgs: system: {
          default = blood-nix.lib.${system}.mkBloodPackage {
            pname = "app";
            version = "0.1.0";
            src = ./.;
            entry = "app.main";
            # For several programs, replace `entry` with:
            # programs = [ { name = "app"; entry = "app.main"; } ];
            # After `blood pkg add` creates package.lock here, build once with
            # `pkgCacheHash = pkgs.lib.fakeHash;`, then paste the hash Nix prints.
            # pkgCacheHash = "sha256-…";
          };
        }
      );

      # Runs the tests of every workspace member.
      checks = forEach (
        pkgs: system: {
          default = blood-nix.lib.${system}.mkBloodTest {
            pname = "app";
            version = "0.1.0";
            src = ./.;
          };
        }
      );

      devShells = forEach (
        pkgs: system: {
          default = blood-nix.lib.${system}.mkShell {
            # Link the version-matched Blood agent skill into .claude/skills
            # and .agents/skills on shell entry.
            installSkill = true;
          };
        }
      );

      formatter = forEach (pkgs: _: pkgs.nixfmt);
    };
}
