# app

A Blood program managed with Nix.

```sh
nix develop          # Blood compiler, Clang, WASM tools, and the agent skill
blood test           # run tests
blood run            # build and run
blood-wasm build --target wasm32-wasip1 -o app.wasm   # wasm (works on Linux too)
nix build            # reproducible release build -> ./result/bin/app
nix run              # build and run from Nix
nix flake check -L   # build + test in the Nix sandbox

# After `nix flake update` brings a newer Blood compiler:
blood-upgrade --dry-run   # preview pkg update / rewrite / lint --fix
blood-upgrade             # run Blood's changelog Upgrade steps, then blood check
```

`blood guide` prints the language guide; `AGENTS.md` points coding agents there.
The dev shell links the version-matched Blood agent skill into
`.claude/skills/blood` and `.agents/skills/blood` (set `BLOOD_SKILL_INSTALL=0`
to skip, or run `blood-skill-install --copy`).
