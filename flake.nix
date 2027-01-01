{
  # Single source of truth for the Blood version this flake packages is
  # nix/blood-release.json. Keep flake git tags in lockstep: `v<release.version>`.
  description = "Nix flake for Blood (version pinned in nix/blood-release.json, tags v<Blood version>): compiler, builders, dev shells, editors, agent skill, checks and auto-update";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/78cc855faf4382e44b781c23bf9f456b924ef0e2";

  outputs =
    { self, nixpkgs }:
    let
      inherit (nixpkgs) lib;
      release = builtins.fromJSON (builtins.readFile ./nix/blood-release.json);
      systems = builtins.attrNames release.assets;
      forEach = f: lib.genAttrs systems (system: f nixpkgs.legacyPackages.${system} system);

      compiler = pkgs: pkgs.callPackage ./nix/blood.nix { };
      helpers =
        pkgs:
        let
          blood = compiler pkgs;
        in
        pkgs.callPackage ./nix/lib.nix {
          inherit blood;
          skill = blood.passthru.skill;
          skillUpstream = blood.passthru.skillUpstream;
          skillInstall = blood.passthru.skillInstall;
          upgrade = pkgs.callPackage ./nix/upgrade.nix { inherit blood; };
        };
      editorsOf =
        pkgs:
        let
          blood = compiler pkgs;
        in
        pkgs.callPackage ./nix/editors.nix {
          inherit blood;
        };
    in
    {
      packages = forEach (
        pkgs: _:
        let
          blood = compiler pkgs;
          editors = editorsOf pkgs;
          upgrade = pkgs.callPackage ./nix/upgrade.nix { inherit blood; };
        in
        {
          blood = blood;
          blood-upgrade = upgrade;
          blood-skill = blood.passthru.skillUpstream;
          blood-skill-nix = blood.passthru.skill;
          blood-skill-install = blood.passthru.skillInstall;
          blood-scaffold-skill = pkgs.callPackage ./nix/scaffold-skill.nix { };
          inherit (editors)
            blood-grammar
            blood-nvim
            blood-grammar-plugin
            neovim-blood
            zed-blood-extension
            ;
          default = blood;
        }
      );

      apps = forEach (
        pkgs: _:
        let
          blood = compiler pkgs;
          editors = editorsOf pkgs;
        in
        {
          default = {
            type = "app";
            program = lib.getExe blood;
            meta.description = "The Blood compiler";
          };
          update = {
            type = "app";
            program = lib.getExe (pkgs.callPackage ./nix/update.nix { });
            meta.description = "Update nix/blood-release.json to a Blood release";
          };
          upgrade = {
            type = "app";
            program = lib.getExe (pkgs.callPackage ./nix/upgrade.nix { inherit blood; });
            meta.description = "Run Blood's documented upgrade steps in the current project";
          };
          neovim = {
            type = "app";
            program = lib.getExe editors.neovim-blood;
            meta.description = "Neovim with Blood highlighting, folds and blood lsp";
          };
        }
      );

      overlays.default = final: _prev: {
        blood = final.callPackage ./nix/blood.nix { };
      };

      devShells = forEach (
        pkgs: _:
        let
          h = helpers pkgs;
        in
        {
          default = h.mkShell {
            installSkill = true;
            packages = [
              pkgs.nixd
              pkgs.nixfmt
              pkgs.wasmtime
              pkgs.wabt
              pkgs.binaryen
            ];
            shellHook = ''
              blood cache prune --max-gb 1 >/dev/null 2>&1 || true
            '';
          };
          ci = h.mkShell {
            wasm = false;
            installSkill = false;
          };
        }
      );

      lib = forEach (
        pkgs: _:
        (helpers pkgs)
        // {
          inherit release;
          bloodVersion = release.version;
        }
      );

      checks = forEach (
        pkgs: _:
        import ./nix/checks.nix {
          inherit pkgs;
          blood = compiler pkgs;
          bloodLib = helpers pkgs;
        }
      );

      formatter = forEach (pkgs: _: pkgs.callPackage ./nix/format.nix { });

      templates.default = {
        path = ./templates/default;
        description = "A Blood project with a flake, a program, a test and a dev shell";
        welcomeText = ''
          nix develop          # compiler, clang, wasm tools, agent skill
          blood test           # run tests
          nix build && nix run # reproducible build and run
          nix flake check -L   # build + test in the sandbox
        '';
      };

      templates.workspace = {
        path = ./templates/workspace;
        description = "A Blood workspace: a program and a library, with a flake, tests and a dev shell";
        welcomeText = ''
          nix develop          # compiler, clang, wasm tools, agent skill
          blood test           # run every member's tests
          blood new NAME       # new member; add it to workspace.blood
          nix build && nix run # reproducible build and run
          nix flake check -L   # build + test in the sandbox
        '';
      };

      # Cachix binary cache (see README "Binary cache"). Nix honors this only
      # when the flake is trusted (--accept-flake-config or trusted-users).
      nixConfig = {
        extra-substituters = [ "https://steveyackey-blood-nix.cachix.org" ];
        extra-trusted-public-keys = [
          "steveyackey-blood-nix.cachix.org-1:cT3U0YUaMLIL+M23RYL0/bxAk6vpZkrsFP/zxA73d1A="
        ];
      };
    };
}
