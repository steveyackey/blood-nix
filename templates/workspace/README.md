# app

A Blood workspace managed with Nix. `workspace.blood` lists its packages: the
program in `app/` and the library in `greeting/`.

```sh
nix develop          # Blood compiler, Clang, WASM tools, and the agent skill
blood test           # run the tests of every package
blood run app.main   # build and run
nix build            # reproducible release build -> ./result/bin/app
nix run              # build and run from Nix
nix flake check -L   # build + test in the Nix sandbox
```

To add a package, run `blood new NAME` (`--lib` for a library) and add `NAME` to
`members` in `workspace.blood`. Another package uses it with
`deps: [Dep { name: "NAME" }]`. To build its program with Nix, add it to
`programs` in `flake.nix`.

After `nix flake update` brings a newer Blood compiler, run
`blood-upgrade --dry-run`, then `blood-upgrade`.

`blood guide` prints the language guide; `AGENTS.md` points coding agents there.
The dev shell links the version-matched Blood agent skill into
`.claude/skills/blood` and `.agents/skills/blood` (set `BLOOD_SKILL_INSTALL=0`
to skip, or run `blood-skill-install --copy`).
