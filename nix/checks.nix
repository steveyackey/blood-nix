# `nix flake check -L` entries for one system. Everything here runs offline
# in Nix builds except fixed-output package fetches (deps-offline).
{
  pkgs,
  blood,
  bloodLib,
}:
let
  inherit (pkgs) lib;

  # Both fixtures with a dependency fetch the same `csv` commit, so the same
  # cache. scripts/refresh-fixture-hash.sh rewrites this for a new Blood.
  pkgCacheHash = "sha256-4Srdyp/DaQaRZogNJK6EEiImB6XtDfGL10dWs84w13g=";

  hello = bloodLib.mkBloodPackage {
    pname = "hello";
    version = "0.1.0";
    src = ../tests/fixtures/hello;
  };

  # The library fixture: no entry, just tests run by `blood test`.
  testSuite = bloodLib.mkBloodTest {
    pname = "tests";
    version = "0.1.0";
    src = ../tests/fixtures/tests;
  };

  # One dependency (`csv`) fetched by the fixed-output FOD, then built offline.
  helloDeps = bloodLib.mkBloodPackage {
    pname = "hello";
    version = "0.1.0";
    src = ../tests/fixtures/deps;
    inherit pkgCacheHash;
    programs = [
      {
        name = "hello";
        entry = "hello.main";
      }
    ];
  };

  # A workspace: `hello` uses the member `rows`, which has the dependency. The
  # program has the name of its member's folder.
  helloWorkspace = bloodLib.mkBloodPackage {
    # Another pname than the fixture above, or Nix would reuse its cache.
    pname = "hello-workspace";
    version = "0.1.0";
    src = ../tests/fixtures/workspace;
    inherit pkgCacheHash;
    programs = [
      {
        name = "hello";
        entry = "hello.main";
      }
    ];
  };

  helloWasm = bloodLib.mkBloodPackage {
    pname = "hello-wasm";
    version = "0.1.0";
    src = ../tests/fixtures/hello;
    target = "wasm32-wasip1";
    programs = [
      {
        name = "hello.wasm";
        entry = "hello.main";
      }
    ];
  };

  # A static program, with musl in place of glibc. Blood looks for musl in the
  # folders that Debian has, and trusts no links out of them, so these are copies.
  muslTarget = "${pkgs.stdenv.hostPlatform.parsed.cpu.name}-unknown-linux-musl";
  muslSysroot = pkgs.runCommand "blood-musl-sysroot" { } ''
    dir=${pkgs.stdenv.hostPlatform.parsed.cpu.name}-linux-musl
    mkdir -p $out/usr/include $out/usr/lib
    cp -rL ${lib.getDev pkgs.musl}/include $out/usr/include/$dir
    cp -rL ${lib.getLib pkgs.musl}/lib $out/usr/lib/$dir
  '';
  helloStatic = bloodLib.mkBloodPackage {
    pname = "hello";
    version = "0.1.0";
    src = ../tests/fixtures/static;
    target = muslTarget;
    extraEnv.BLOOD_MUSL_SYSROOT = "${muslSysroot}";
  };

  toolchain = blood.passthru.toolchain or blood;
  skill = blood.passthru.skill;
  skillUpstream = blood.passthru.skillUpstream;
  skillDir = "${skill}/share/skills/blood/blood";
  skillDirUpstream = "${skillUpstream}/share/skills/blood/blood";
in
{
  blood-version = pkgs.runCommand "blood-check-version" { } ''
    v=$(${lib.getExe blood} --version)
    case "$v" in
      "blood ${blood.version}"*) ;;
      *) echo "unexpected version: $v" >&2; exit 1 ;;
    esac
    touch $out
  '';

  hello = pkgs.runCommand "blood-check-hello" { } ''
    got=$(${hello}/bin/hello)
    if [ "$got" != "hello from hello" ]; then
      echo "unexpected hello output: $got" >&2
      exit 1
    fi
    touch $out
  '';

  # mkBloodTest itself: building it runs `blood test` in checkPhase.
  tests = testSuite;

  deps-offline =
    pkgs.runCommand "blood-check-deps-offline" { passthru = { inherit (helloDeps) pkgCache; }; }
      ''
        got=$(${helloDeps}/bin/hello)
        if [ "$got" != "hello from hello" ]; then
          echo "unexpected deps hello output: $got" >&2
          exit 1
        fi
        touch $out
      '';

  workspace =
    pkgs.runCommand "blood-check-workspace" { passthru = { inherit (helloWorkspace) pkgCache; }; }
      ''
        got=$(${helloWorkspace}/bin/hello)
        if [ "$got" != "hello from workspace" ]; then
          echo "unexpected workspace output: $got" >&2
          exit 1
        fi
        touch $out
      '';

  wasm =
    pkgs.runCommand "blood-check-wasm"
      {
        nativeBuildInputs = [ pkgs.wasmtime ];
      }
      ''
        export HOME=$TMPDIR
        export XDG_CACHE_HOME=$TMPDIR/cache
        mkdir -p "$HOME" "$XDG_CACHE_HOME"
        got=$(wasmtime ${helloWasm}/bin/hello.wasm)
        if [ "$got" != "hello from hello" ]; then
          echo "unexpected wasm output: $got" >&2
          exit 1
        fi
        touch $out
      '';

  # The light scaffolding skill: a pointer to `nix flake init -t`.
  scaffold-skill = pkgs.callPackage ../nix/scaffold-skill.nix { };

  # The shipped skill is the exact archive skill for this compiler version.
  skill = pkgs.runCommand "blood-check-skill" { } ''
    test "$(cat ${skillDir}/.version)" = "${blood.version}"
    grep -Fxq 'name: blood' ${skillDir}/SKILL.md
    grep -Fq '## Install (Nix)' ${skillDir}/SKILL.md
    test -s ${blood.passthru.skill}/share/skills/blood/blood/SKILL.md
    for f in SKILL.md std.sig pkg.sig .version \
             references/language.md references/errors.md references/traps.md \
             examples/hello.blood; do
      test -s "${skillDir}/$f"
    done
    if [ -f ${skillDir}/references/packages.md ]; then
      test -s ${skillDir}/references/packages.md
      grep -Fq 'blood pkg add' ${skillDir}/references/packages.md
      grep -Fq 'references/packages.md' ${skillDir}/SKILL.md
    fi
    diff -r ${skillDirUpstream} ${toolchain}/libexec/blood/share/skill
    touch $out
  '';

  # A link to another version's skill is replaced also while that version is
  # still in the store, and nothing is left beside it.
  skill-install = pkgs.runCommand "blood-check-skill-install" { } ''
    for rel in .claude/skills .agents/skills; do
      mkdir -p "p/$rel"
      ln -s ${skillDirUpstream} "p/$rel/blood"
    done
    ${lib.getExe blood.passthru.skillInstall} --root "$PWD/p"
    for rel in .claude/skills .agents/skills; do
      test "$(readlink "p/$rel/blood")" = ${skillDir}
      test "$(ls -A "p/$rel")" = blood
    done
    touch $out
  '';

  # The skill's generated `blood guide std` block matches this compiler.
  skill-guide-std =
    pkgs.runCommand "blood-check-skill-guide-std"
      {
        nativeBuildInputs = [
          blood
          pkgs.coreutils
          pkgs.gnugrep
          pkgs.gnused
          pkgs.diffutils
          pkgs.gawk
        ];
      }
      ''
        export HOME=$TMPDIR BLOOD_TOOLCHAIN=local
        blood guide std > $TMPDIR/guide-std.txt
        awk '/<!-- BEGIN GENERATED: guide-std -->/{f=1;next}
             /<!-- END GENERATED: guide-std -->/{f=0} f' \
          ${skillDir}/SKILL.md | sed '1d;$d' > $TMPDIR/block.txt
        diff -u $TMPDIR/block.txt $TMPDIR/guide-std.txt
        # 0.0.26+ stages standalone guide cards in share/guide; check them when present.
        guide=${toolchain}/libexec/blood/share/guide
        if [ -d "$guide" ]; then
          blood guide list >/dev/null
          test -s "$guide/topics.tsv"
          while IFS=$'\t' read -r id _max _title _summary; do
            case "$id" in "" | \#*) continue ;; esac
            test -s "$guide/$id.md"
            blood guide "$id" >/dev/null
          done < "$guide/topics.tsv"
        fi
        touch $out
      '';

  format =
    pkgs.runCommand "blood-check-format"
      {
        nativeBuildInputs = [ pkgs.nixfmt ];
      }
      ''
        mapfile -t files < <(find ${../.} -type f -name '*.nix' -not -path '*/.*/*' | sort)
        nixfmt --check "''${files[@]}"
        touch $out
      '';
}
// lib.optionalAttrs pkgs.stdenv.hostPlatform.isLinux {
  # It runs, asks for no loader, and its C saw musl's headers.
  static = pkgs.runCommand "blood-check-static" { } ''
    got=$(${helloStatic}/bin/hello)
    if [ "$got" != "hello from musl" ]; then
      echo "unexpected static output: $got" >&2
      exit 1
    fi
    ${pkgs.stdenv.cc.bintools.bintools}/bin/readelf -lW ${helloStatic}/bin/hello > headers
    grep -q LOAD headers
    if grep -E 'INTERP|DYNAMIC' headers; then exit 1; fi
    # Without musl's folders nothing of glibc takes their place.
    echo '#include <stdio.h>' > probe.c
    ${blood.passthru.cc}/bin/clang -nostdlibinc -c probe.c -o probe.o
    if ${blood.passthru.cc}/bin/clang --target=${muslTarget} -nostdlibinc -c probe.c -o probe.o; then exit 1; fi
    touch $out
  '';
}
