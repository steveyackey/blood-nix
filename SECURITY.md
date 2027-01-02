# Security policy

## Report a vulnerability

Report it privately through [GitHub](https://github.com/steveyackey/blood-nix/security/advisories/new). Please don't open a public issue. Include:

- The blood-nix commit or tag, and the output of `blood --version`.
- Your operating system and architecture.
- The smallest example that shows the problem, and what an attacker could do with it.

Only the newest commit on `main` gets fixes. Tags name a Blood release and don't move.

## What belongs here

Anything this repository adds around Blood, such as:

- A way to get a compiler, package or cached build other than the one that is pinned by hash.
- The update and CI workflows, and the credentials they use.
- The wrappers, builders, dev shells, templates, agent skills and editor packages.

Report a fault in Blood itself, such as in the compiler, its standard library or its packages, to [Blood](https://github.com/anomalyco/blood/security/policy).
