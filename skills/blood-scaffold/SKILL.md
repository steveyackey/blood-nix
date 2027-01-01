---
name: blood-scaffold
description: Create or scaffold a new Blood project with Nix using the blood-nix flake template (flake, dev shell, package.blood, main.blood, tests, agent skill). Use when starting a new Blood project, adding Nix to a Blood project, or asked to set up Blood with flakes.
---

# Scaffold a Blood project with Nix

Use the `blood-nix` template instead of hand-writing a flake:

```sh
nix flake init -t github:steveyackey/blood-nix
nix develop          # Blood compiler, clang, wasm tools, agent skill
blood test
nix build && nix run
```

For several packages in one repository, use the workspace template instead:
`nix flake init -t github:steveyackey/blood-nix#workspace`. It writes
`workspace.blood` with a program (`app/`) and a library (`greeting/`). Add a
member with `blood new NAME` and list it in `members`.

The default template writes `flake.nix`, `package.blood`, `main.blood`, `AGENTS.md`,
`CLAUDE.md` and ignores. While working on a local `blood-nix` checkout, use
`nix flake init -t path:/path/to/blood-nix` (or pass
`--override-input blood-nix path:/path/to/blood-nix` to `nix` commands).

- The project's `flake.lock` pins the Blood compiler. Update deliberately:
  `nix flake update`, then in `nix develop` run `blood-upgrade --dry-run` and
  `blood-upgrade` (it runs the Upgrade steps from Blood's release notes:
  `blood pkg update`, `blood rewrite --to … --from …`, `blood lint --fix`,
  `blood check`).
- Do not run the curl installer, `blood update` or `blood toolchain install`;
  the compiler comes from Nix (`BLOOD_TOOLCHAIN=local`).
- The dev shell links the version-matched Blood skill at
  `.claude/skills/blood` and `.agents/skills/blood`. For language, stdlib and
  CLI help use `blood guide`, `blood guide std`, `blood guide list`, or
  `AGENTS.md`.
