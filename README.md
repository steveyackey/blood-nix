# blood-nix

The Nix flake for [Blood](https://github.com/anomalyco/blood) (`anomalyco/blood`):
the compiler, reproducible builds and tests for Blood projects, dev shells,
editor support, the version-matched agent skill, and checks that keep all of
it honest.

> [!WARNING]
> **Blood is early pre-alpha.** Upstream says it will change a lot, with no
> backward compatibility before 1.0. The ownership checker has known gaps, and
> the cryptography/TLS libraries are unaudited. Do not use them in production.

## Quick start

```sh
nix run github:steveyackey/blood-nix -- --version   # run the compiler
nix profile install github:steveyackey/blood-nix     # install `blood`
```

New project from the template:

```sh
nix flake init -t github:steveyackey/blood-nix
nix develop          # blood, clang, wasm tools, agent skill
blood test
nix build && nix run
```

For several packages in one repository, start from the workspace template
(`workspace.blood`, a program and a library):

```sh
nix flake init -t github:steveyackey/blood-nix#workspace
```

### Versioning

`blood-nix` versions track upstream Blood exactly: the single source of truth
is `nix/blood-release.json` (`"version": "0.0.25"`), every `blood` package has
`version = "0.0.25"`, `lib.<system>.bloodVersion` exposes it, and git tags are
`v<blood version>` — currently `v0.0.25` (tag annotations name the Blood
version too). The auto-update workflow creates and pushes `vX.Y.Z` when it bumps
to a new Blood release. Flake-only fixes between Blood releases stay on `main`
without moving the tag; the packaged Blood version never changes without the
version string and tag changing with it.

```sh
nix eval github:steveyackey/blood-nix#blood.version      # "0.0.25"
nix eval github:steveyackey/blood-nix#lib.aarch64-darwin.bloodVersion  # "0.0.25"
nix run github:steveyackey/blood-nix -- --version        # blood 0.0.25 ...
git ls-remote --tags https://github.com/steveyackey/blood-nix   # v0.0.25
```

Pin a project to an exact Blood release with
`blood-nix.url = "github:steveyackey/blood-nix?ref=v0.0.25";` (the template
uses `main` plus `flake.lock` so `nix flake update` can advance it); the
template's `flake.lock` records the exact commit.

### Install globally or just the dev shell?

Prefer the **project dev shell** (`nix develop`, optionally with direnv):
Blood changes daily and has no backward compatibility before 1.0, so each
project's `flake.lock` pins one compiler version, CI uses that same version,
and updates are deliberate (`nix flake update`, then `blood-upgrade`). The
auto-updating repo never changes an existing project's pin behind its back.

A global install (`nix profile install github:steveyackey/blood-nix`) is
optional convenience for scratch projects, `blood guide`, or `blood new`. It
does not auto-update (you run `nix profile upgrade`), and mixing a global
compiler with a project's pinned one causes confusing syntax or package-lock
drift. If you want a global compiler on a NixOS/nix-darwin machine, pin the
same blood-nix flake input in your system config rather than using `nix
profile`; even then, project dev shells remain the source of truth. The
version-independent `blood-scaffold` skill is the one thing that is best
installed globally (see below). Never run the curl installer, `blood update`
or `blood toolchain install` under Nix.

Supported hosts: `aarch64-darwin`, `aarch64-linux`, `x86_64-linux`. Blood is
prebuilt by upstream for those hosts; Intel macOS and Windows are not
supported here. WebAssembly targets (`wasm32-unknown-unknown`,
`wasm32-wasip1`) are built with the nixpkgs Clang + `wasm-ld` in the dev shell
and `mkBloodPackage { target = ...; }`.

On Linux, `--target x86_64-unknown-linux-musl` (or `aarch64-...`) gives a static
program that needs nothing of the machine it runs on. Set
`BLOOD_MUSL_SYSROOT` to a folder that holds musl as Debian lays it out: copy
the lines of `muslSysroot` in `nix/checks.nix`, which make one from nixpkgs'
musl. A package's C that unwinds the stack (`_Unwind_Backtrace`) does not link
there, as gcc's library for it is made for glibc.

## Outputs

| Output | What it is |
| --- | --- |
| `packages.<system>.blood` (default) | The Blood 0.0.25 compiler, `blood-dev`, `std-store`, `share/skill`, `share/migrations`, licenses. Release archive pinned by SHA-256 in `nix/blood-release.json`. |
| `packages.<system>.blood-skill` | The archive's agent skill, verbatim, at `$out/share/skills/blood/blood` (nixpkgs `installAgentSkills` layout; `passthru.skillDir` points there). |
| `packages.<system>.blood-skill-nix` | Same skill with the upstream `## Install` section replaced by Nix instructions (default everywhere below). |
| `packages.<system>.blood-skill-install` | Idempotent linker: `blood-skill-install [--root DIR] [--copy]` writes `.claude/skills/blood` and `.agents/skills/blood`. |
| `packages.<system>.blood-scaffold-skill` | Light, version-independent pointer skill (`skills/blood-scaffold`): tells agents to run `nix flake init -t github:steveyackey/blood-nix` and use the project dev shell. Install globally; distinct name `blood-scaffold` so it never collides with the compiler's `blood` skill. |
| `packages.<system>.blood-upgrade` | `blood-upgrade`: runs Blood's changelog Upgrade steps (`blood pkg update`, `blood rewrite --to … --from …`, `blood lint --fix`, `blood check`) in the current project. Included in every `mkShell`. |
| `packages.<system>.blood-{grammar,nvim,grammar-plugin}`, `neovim-blood`, `zed-blood-extension` | Editor support: tree-sitter parser, Neovim plugin, self-contained Neovim, Zed dev extension. |
| `apps.<system>.{default,update,upgrade,neovim}` | `nix run .# -- ...`, `nix run .#update -- ...`, `nix run .#upgrade -- ...`, `nix run .#neovim -- file.blood`. |
| `overlays.default` | Adds `blood` to a nixpkgs instance (`nixpkgs.overlays = [ blood-nix.overlays.default ]`). Tested with the pinned nixpkgs only. |
| `lib.<system>.{mkBloodPackage,mkBloodTest,mkShell}` | Reproducible builders for Blood projects; see below. |
| `devShells.<system>.default` | Compiler, `clang-unwrapped`, `lld`, Git, CA certs, `nixd`, `nixfmt`, `wasmtime`, `wabt`, `binaryen`; sets `BLOOD_CC`, `BLOOD_WASM_LD`, `BLOOD_TOOLCHAIN=local`, `BLOOD_GIT`; includes `blood-wasm`; installs the agent skill (`installSkill = true`). |
| `devShells.<system>.ci` | Minimal shell (no wasm packages, no skill install). |
| `checks.<system>` | `blood-version`, `hello`, `tests`, `deps-offline`, `workspace`, `wasm`, `static` (Linux), `skill`, `skill-guide-std`, `format`. |
| `formatter.<system>` | `nixfmt` (run `nix fmt -- <files>` or `nix fmt -- --check <files>`). |
| `templates.workspace` | The same for a Blood workspace: `workspace.blood`, a program `app` and a library `greeting`. |
| `templates.default` | Blood app template with a flake, program, test, `AGENTS.md`/`CLAUDE.md` and skill ignore rules. |

## Building Blood projects

The template's `flake.nix` uses `blood-nix.lib`:

```nix
{
  inputs = {
    blood-nix.url = "github:steveyackey/blood-nix";
    nixpkgs.follows = "blood-nix/nixpkgs";
  };

  outputs = { self, blood-nix, nixpkgs }:
    let system = "aarch64-darwin"; # or forEach over the three systems
    in {
      packages.${system}.default = blood-nix.lib.${system}.mkBloodPackage {
        pname = "app";
        version = "0.1.0";
        src = ./.;
        entry = "app.main";
        # pkgCacheHash = "sha256-…"; # only with package.lock dependencies
      };

      checks.${system}.default = blood-nix.lib.${system}.mkBloodTest {
        pname = "app";
        src = ./.;
      };

      devShells.${system}.default = blood-nix.lib.${system}.mkShell { };
    };
}
```

`mkBloodPackage` args: `pname`, `version` (`"0.1.0"`), `src`, `entry`
(`"<pname>.main"`), `programs` (list of `{ name; entry; mode?; }`, for several
outputs or wasm), `pkgCacheHash`, `doCheck` (default `true`: `blood check`,
`blood lint` in build and `blood test` in check), `doLint`, `target`
(`"wasm32-wasip1"` etc.), `llvmPackages` (default `pkgs.llvmPackages`),
`clang`, `lld`, `extraNativeBuildInputs`, `extraBuildInputs`, `extraEnv`,
`meta`.

`mkBloodTest` args: `pname`, `version`, `src`, `pkgCacheHash`, `target`,
`llvmPackages`, `clang`, `lld`, `testFlags`, `extra*`, `meta`.

`mkShell` args: `packages`, `wasm` (default `true`), `installSkill` (default
`false`; set `true` to link the skill on shell entry), `llvmPackages`, `clang`,
`lld`, `extraEnv`, `shellHook`. On Linux `BLOOD_CC` defaults to the slim native
driver (`blood.passthru.cc`) so native links find crt/gcc; `blood-wasm` switches
to full clang + `wasm-ld` for wasm builds.

Pass `llvmPackages = pkgs.llvmPackages_22;` to any of the three to use that
LLVM for clang/lld (and, on Linux, Blood's slim cc driver). The library
rebuilds the compiler with the same `llvmPackages`; `pkgs.llvmPackages` (the
nixpkgs default, 21.1.8 in the pinned nixpkgs) stays the default.

```nix
packages.${system}.default = blood-nix.lib.${system}.mkBloodPackage {
  pname = "app";
  src = ./.;
  llvmPackages = pkgs.llvmPackages_22;
};
```

Every build is hermetic: caches live under `$TMPDIR`, `BLOOD_OFFLINE=1` forbids
network/toolchain downloads, and `BLOOD_CC` points at `clang-unwrapped` (or
Linux's slim `blood.passthru.cc` for native). Literal `src` paths are cleaned
with `lib.cleanSource`, so `nix build` then `nix flake check` with `src = ./.`
does not trip on the `result` symlink.

## Upgrading a project when the flake updates

Blood's changelog / [Upgrading guide](https://github.com/anomalyco/blood/blob/dev/docs/guide/upgrading.md)
gives the steps for a new compiler version: update dependencies first, then
run the bundled rewrite rules, then the lint fixes and checks:

```sh
export BLOOD_TOOLCHAIN=local
blood pkg update
blood rewrite --to X.Y.Z --from A.B.C          # preview
blood rewrite --to X.Y.Z --from A.B.C --apply
blood lint --fix
blood check && blood test && blood lint
```

`blood-upgrade` (in every `mkShell`, also `nix run .#upgrade --`) runs those
steps for the Blood version in your flake, using the compiler on `PATH`:

```sh
nix flake update        # newer blood-nix -> newer Blood
nix develop
blood-upgrade --dry-run # preview pkg update, rewrite plan and lint fixes
blood-upgrade           # apply migrations, lint --fix, verify with blood check
```

It prints the release's `share/migrations/UPGRADE.md` and `api-diff.txt` paths
when present. `--from X.Y.Z` overrides version detection; otherwise it infers
the previous version from `.blood-nix-version` (written after a successful
run), the previous `flake.lock` in git `HEAD` (looking up
`nix/blood-release.json` at that blood-nix revision), a `toolchain:`
pin, or the `refs/tags/vX.Y.Z` in `package.lock`. It refuses to apply changes
on a dirty git tree unless `--allow-dirty`, never downgrades migrations, and
skips `blood test` (run it yourself; projects without tests exit 2). Options:
`--dry-run`, `--from`, `--to`, `--allow-dirty`, `--skip-verify`,
`--no-lint-fix`.

### Workspaces

With `workspace.blood` at the root of `src`, `mkBloodPackage` and `mkBloodTest`
check, lint and test every member. `entry` or `programs` name the programs to
build, such as `app.main` for the member `app`; `programs` takes those of
several members. `package.lock` lies beside `workspace.blood` and one
`pkgCacheHash` covers the dependencies of all members.

### Dependencies (`package.lock`)

`blood` never fetches dependencies during check/test/build. With a lock file,
provide a fixed-output package cache hash:

```nix
mkBloodPackage {
  pname = "app";
  src = ./.;
  pkgCacheHash = pkgs.lib.fakeHash; # build once, copy the hash Nix reports
}
```

The FOD runs `blood pkg fetch` with `git` + CA certs against `package.blood` and
`package.lock`, removes the nondeterministic `git/` mirror and host-derived
`ffi-symbols/`, and keeps the package trees plus `.ws-*`/`.tag-*`/`.git-*`
receipts. Builds copy that cache to `$TMPDIR/blood-pkgs` and run offline.
`tests/fixtures/deps` is a working example: it depends on the `csv` package via
`.Git { url = "https://github.com/anomalyco/blood.git", rev = "427981f4…", path = "pkg/csv" }`
(a fixed commit, not the compiler's release tag), so the fixture's lock file stays
valid across Blood releases. `pkgCacheHash` can still change with the compiler,
because the cache also holds receipts in the compiler's own format (0.0.26
changed them); the auto-updater recomputes it with
`scripts/refresh-fixture-hash.sh`. In your own project, expect to replace
`pkgCacheHash` when you move to another Blood.

## Dev shell, editors and the agent skill

```sh
nix develop
blood guide            # pointer for humans and agents
blood guide std        # typed stdlib cheat sheet
blood test             # inner loop
blood lsp              # language server over stdio
blood-wasm build --target wasm32-wasip1 -o app.wasm && wasmtime app.wasm
nix run .#neovim -- main.blood
```

With `installSkill = true` (our default dev shell and the template set it;
`mkShell` leaves it opt-in), shell entry links the version-matched skill (the
archive's `share/skill`: a pointer to `blood guide` plus offline references
and examples) into the project at `.claude/skills/blood` and
`.agents/skills/blood`. Claude Code reads `.claude/skills`, Codex reads
`.agents/skills`, and opencode reads both. The installer only acts inside a
git root or a directory with `package.blood`, compares `readlink` so a second
entry is a no-op, replaces only absent/broken/managed Nix links or
`.blood-skill-managed` copies, and never overwrites hand-written skill
directories or symlinks pointing elsewhere. Set `BLOOD_SKILL_INSTALL=0` (or
`CI=1`) to skip, or run `blood-skill-install [--root DIR] [--copy]`.

The skill packages use the nixpkgs 2026 `installAgentSkills` layout,
`$out/share/skills/blood/blood`, with `passthru.skillDir` pointing at it. That
is the best practice for distribution: `environment.pathsToLink =
[ "/share/skills" ]` and home-manager's per-agent `skills` options can consume
it, while our installer remains a convenience (not a global mutation) for
project onboarding. The template ignores the link paths in `.gitignore` and
ships the three-line `AGENTS.md` pointer that `blood new` writes, with
`CLAUDE.md` importing it.

To make the skill global, use home-manager with the canonical path (or the
path-backed `skills = "${pkg}/share/skills/blood";` form):

```nix
programs.claude-code.skills.blood = "${inputs.blood-nix.packages.${system}.blood-skill-nix}/share/skills/blood/blood";
programs.codex.skills.blood = "${inputs.blood-nix.packages.${system}.blood-skill-nix}/share/skills/blood/blood";
programs.opencode.skills.blood = "${inputs.blood-nix.packages.${system}.blood-skill-nix}/share/skills/blood/blood";
```

or `ln -sfn "$(nix build --print-out-paths .#blood-skill-nix)/share/skills/blood/blood" ~/.claude/skills/blood`.

### Scaffolding skill (install globally)

The compiler skill above is version-matched and project-scoped. Scaffolding
happens *before* a project exists, so the flake also ships a tiny,
version-independent skill, `blood-scaffold-skill` (source:
`skills/blood-scaffold/SKILL.md`). It only points agents at
`nix flake init -t github:steveyackey/blood-nix` (plus the local
`path:`/`--override-input` variant), `nix develop`, `blood test`,
`nix build`, and `blood-upgrade`. Once the project exists, its dev shell
(`installSkill = true`) links the full `blood` skill for the pinned compiler.

Keep its skill name `blood-scaffold` (not `blood`): it is a different skill
with a different trigger, and a global `blood` would collide with — and in
Claude Code shadow — the project's version-matched `blood` skill. Install it
globally with the canonical path:

```nix
programs.claude-code.skills.blood-scaffold =
  "${inputs.blood-nix.packages.${system}.blood-scaffold-skill}/share/skills/blood-scaffold/blood-scaffold";
programs.codex.skills.blood-scaffold = # same path
programs.opencode.skills.blood-scaffold = # same path
```

or symlink it once:

```sh
for d in ~/.claude/skills ~/.agents/skills; do
  mkdir -p "$d"
  ln -sfn "$(nix build --print-out-paths github:steveyackey/blood-nix#blood-scaffold-skill)/share/skills/blood-scaffold/blood-scaffold" "$d/blood-scaffold"
done
```

> Claude Code gives personal skills precedence over project skills. If you
> still have the old installer-owned `~/.claude/skills/blood` (v0.0.20), remove
> or replace it, or the project-level v0.0.25 skill will be shadowed.

Blood 0.0.26+ adds a generated `references/packages.md` catalogue and stages
`share/guide` cards. `blood.nix`/`skill.nix` copy the archive wholesale and
symlink `share/guide` when present; `nix flake check` conditionally verifies
`references/packages.md` and every `share/guide` card once the pinned archive
ships them. The `skill-guide-std` check extracts the generated
`<!-- BEGIN GENERATED: guide-std -->` block from `SKILL.md` and diffs it
against `blood guide std` from the pinned compiler, so skill/guide drift is
caught on upgrades.

### Editor details

- `blood-grammar` is `anomalyco/tree-sitter-blood` built with
  `tree-sitter.buildGrammar`; `blood-nvim` is `editors/nvim` (vendored from
  `anomalyco/blood` `340ffbaa0d4cc0004f39947a60f9970395720d49`, MIT);
  `neovim-blood` wraps Neovim 0.11+ with highlighting, folds, `blood lsp`, and
  `blood` on `PATH`. `nix run .#neovim -- file.blood` or put
  `packages.<system>.neovim-blood` in `environment.systemPackages`.
- `zed-blood-extension` exposes the dev extension at
  `$out/share/zed/extensions/blood`; install it in Zed with
  `zed: install dev extension`.
- `nix/nvim-init.lua` is the LSP/fold setup from upstream's Neovim README.

## On Linux

The compiler runs as any other program, without a sandbox of its own, so it
sees the machine as it is:

- With the default `BLOOD_CC` it links with the lld of this package. If you set
  `BLOOD_CC` to another clang, Blood may pick an `ld.lld` of the machine.
- `/nix/store` is mounted as the machine has it. Up to the first v0.0.28 it was
  read-only for Blood and the tests it ran, also where the machine has it
  writable, as outside NixOS.

## Checks and CI

```sh
nix flake check -L                         # current system, builds all checks
nix flake check --all-systems --no-build -L  # evaluate every output on all systems
nix fmt -- --check <files>                 # formatting
```

`nix flake check` only builds `checks.*` and evaluates packages/devShells, so
CI also runs `nix build .#packages.<system>.default` and tests the template
from a fresh directory with a local input override.

`.github/workflows/ci.yml` runs on `aarch64-darwin`, `x86_64-linux`, and
`aarch64-linux`. The Linux jobs use Ubuntu 24.04, which lets no ordinary
program make a user namespace: Blood runs without one.

## Updating Blood

```sh
nix run .#update -- --check      # exit 0 if pinned release is current, 1 if not
nix run .#update                 # follow latest GitHub release
nix run .#update -- 0.0.25       # pin an explicit version (accepts v0.0.25)
```

`scripts/update-blood.py` (packaged as `apps.update`, also on PATH in the dev
shell) fetches the release's `SHA256SUMS.txt`, rejects malformed or duplicate
entries, cross-checks each archive against the GitHub release API's own
`digest` when present (authenticated with `GH_TOKEN`/`GITHUB_TOKEN` when set),
converts hashes to SRI under `assets.<system>.hash`, and atomically rewrites
`nix/blood-release.json` (temp file + rename, `fsync`). Nothing else is
edited; review the JSON diff, then run `nix flake check -L`. The updater never
touches `flake.lock` (only nixpkgs is locked) and does not need to download
the ~400 MB archives. The auto-update workflow runs `nix flake check -L` on
the new pin before pushing, so Nix's own fetch hash check is the final gate.

New releases are roughly daily while Blood is pre-alpha, so the repo also
updates itself on GitHub: `.github/workflows/update.yml` polls the latest
release every 15 minutes (GitHub Actions' minimum schedule is 5 minutes, and
scheduled runs can be delayed or paused on inactive repos), runs
`nix run .#update`, then runs `blood-upgrade` with the new compiler on `templates/default` and
the `tests/fixtures/*` packages (applying Blood's changelog migration scripts
to them), refreshes the dependency fixture's `pkgCacheHash`, and runs `nix flake check -L` on the new version — compiler,
skill/catalogue/guide checks and fixtures — before committing
`nix/blood-release.json` and any migrated template/fixture changes to `main`.
A broken upstream release therefore fails the update workflow loudly instead
of landing silently. Use
`workflow_dispatch` to trigger it by hand, or run `nix run .#update` locally.
(There is no cross-repository GitHub release event, so polling is the
GitHub-native mechanism; if branch protection blocks direct pushes, switch
the last step to a `gh pr create`/auto-merge.)

## Binary cache (Cachix)

Builds are published to the public Cachix cache
[`steveyackey-blood-nix`](https://steveyackey-blood-nix.cachix.org)
(public key `steveyackey-blood-nix.cachix.org-1:cT3U0YUaMLIL+M23RYL0/bxAk6vpZkrsFP/zxA73d1A=`).
`flake.nix` declares it in `nixConfig`, so Nix uses it automatically when the
flake is trusted (`--accept-flake-config` or `trusted-users`). To add it
without trusting flake config:

```sh
cachix use steveyackey-blood-nix
# or in ~/.config/nix/nix.conf:
# substituters = https://steveyackey-blood-nix.cachix.org https://cache.nixos.org
# trusted-public-keys = steveyackey-blood-nix.cachix.org-1:cT3U0YUaMLIL+M23RYL0/bxAk6vpZkrsFP/zxA73d1A= cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY=
```

The GitHub repository has the repository variable
`CACHIX_CACHE_NAME=steveyackey-blood-nix` and the secret
`CACHIX_AUTH_TOKEN` with write access. The CI workflow probes
`https://$CACHIX_CACHE_NAME.cachix.org/nix-cache-info`, skips Cachix until the
cache is live, and pushes `blood`, skills, checks, editor packages, and the
template's closures on pushes to `main`/tags. Pull requests are read-only
substitutes (the workflow disables pushing on `pull_request`). User projects
still build locally; the cache does not hold arbitrary project builds. The
scheduled `update-blood` workflow does not push to Cachix; it starts CI on
`main`, which caches the new release.

## Not provided

- Building the Blood compiler from source (upstream ships prebuilt archives
  for the three hosts).
- Windows and Intel macOS packages.
- NixOS/home-manager modules beyond the skill `programs.*.skills.blood`
  examples above; wiring `packages.<system>.blood` into
  `environment.systemPackages` is one line.
- `bloodtest` (separate flake: `github:steveyackey/bloodtest`).

## Files

`nix/blood-release.json` pins the compiler version and archive hashes;
`nix/blood.nix` packages the archive; `nix/skill.nix` builds the skill packages
and installer; `nix/lib.nix` holds `mkBloodPackage`/`mkBloodTest`/`mkShell`;
`nix/editors.nix` builds editor packages from vendored MIT sources in
`editors/`; `nix/checks.nix` defines flake checks; `nix/update.nix` +
`scripts/update-blood.py` update the pin; `templates/default/` and
`templates/workspace/` are the project templates; `tests/fixtures/` feeds the checks; `.github/workflows/ci.yml` and
`.github/workflows/update.yml` run CI and the auto-updater; `nix/upgrade.nix` +
`scripts/upgrade-project.py` provide `blood-upgrade`. `devenv.nix`/`devenv.yaml` are
kept as an alternative devenv.sh shell for working on this repository.

## License

[MIT](LICENSE). Blood and the vendored editor files are MIT too, Copyright (c) 2026
Anomaly.
