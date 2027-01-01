# Reusable builders exported as `blood-nix.lib.<system>` and used by this
# repository's own checks, dev shells and template.
#
#   mkBloodPackage { pname; src; ... }  -> package derivation (offline build)
#   mkBloodTest    { pname; src; ... }  -> derivation that runs `blood test`
#   mkShell        { ... }              -> dev shell with compiler, clang, wasm
#
# Builds are hermetic: HOME, BLOOD_CACHE_DIR and BLOOD_PKG_CACHE live under
# $TMPDIR, BLOOD_OFFLINE=1 forbids network/toolchain downloads, and projects
# with dependencies pull a fixed-output package cache built by `blood pkg fetch`.
{
  pkgs,
  blood,
  # LLVM used for clang/lld and, on Linux, Blood's slim native cc driver. The
  # flake's `lib.<system>` entry points rebuild `blood` with a caller-chosen
  # `llvmPackages`; this is the default for the repository's own builds.
  llvmPackages ? pkgs.llvmPackages,
  # `blood.passthru.skill` (Nix-adjusted) and friends.
  skill,
  skillUpstream,
  skillInstall,
  upgrade,
}:
let
  inherit (pkgs)
    lib
    stdenv
    cacert
    git
    ;

  defaultLlvmPackages = llvmPackages;

  isWasmTarget = target: target != null && lib.hasPrefix "wasm32" target;

  # On Linux native builds Blood uses its slim packaged driver, built from the
  # same LLVM as the compiler. Keep using it only when it matches the selected
  # LLVM (a direct lib.nix caller may pass another one).
  linuxNativeClang =
    {
      llvmPackages,
      fallback ? llvmPackages.clang-unwrapped,
    }:
    let
      cc = blood.passthru.cc or null;
    in
    if cc != null && (cc.passthru.clang.version or "") == llvmPackages.clang-unwrapped.version then
      cc
    else
      fallback;

  # clang-unwrapped avoids cc-wrapper hardening flags that break wasm targets.
  # On Linux native builds this defaults to Blood's slim packaged driver.
  clangFor =
    {
      target ? null,
      clang ? null,
      llvmPackages ? defaultLlvmPackages,
    }:
    if clang != null then
      clang
    else if stdenv.hostPlatform.isLinux && !isWasmTarget target then
      linuxNativeClang { inherit llvmPackages; }
    else
      llvmPackages.clang-unwrapped;

  mkPkgCache =
    {
      pname,
      version,
      src,
      pkgCacheHash,
      meta ? { },
    }:
    stdenv.mkDerivation {
      pname = "${pname}-packages";
      inherit version;
      src = lib.fileset.toSource {
        root = src;
        # A workspace has one package.lock at its root, and the manifests that
        # it locks are those of the members.
        fileset =
          if builtins.pathExists (src + "/workspace.blood") then
            lib.fileset.unions [
              (src + "/workspace.blood")
              (src + "/package.lock")
              (lib.fileset.fileFilter (file: file.name == "package.blood") src)
            ]
          else
            lib.fileset.unions [
              (src + "/package.blood")
              (src + "/package.lock")
            ];
      };
      nativeBuildInputs = [
        blood
        cacert
        git
      ];
      env = {
        BLOOD_TOOLCHAIN = "local";
        BLOOD_GIT = lib.getExe git;
      };
      # The caller's proxy, and NIX_SSL_CERT_FILE for its root certificate.
      impureEnvVars = lib.fetchers.proxyImpureEnvVars;
      buildPhase = ''
        runHook preBuild
        export HOME=$TMPDIR
        export BLOOD_CACHE_DIR=$TMPDIR/blood-cache
        export BLOOD_PKG_CACHE=$out/cache
        # cacert's setup hook keeps a readable NIX_SSL_CERT_FILE of the caller
        # and else uses its own bundle. The sandbox hides most callers' files,
        # but Nix puts its `ssl-cert-file` at this path for a fetch like this.
        # pkgCacheHash, not TLS, is what vouches for the packages.
        if [ "$NIX_SSL_CERT_FILE" = ${cacert}/etc/ssl/certs/ca-bundle.crt ] \
          && [ -r /etc/ssl/certs/ca-certificates.crt ]; then
          export NIX_SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt
        fi
        export SSL_CERT_FILE=$NIX_SSL_CERT_FILE GIT_SSL_CAINFO=$NIX_SSL_CERT_FILE
        mkdir -p "$BLOOD_CACHE_DIR" "$BLOOD_PKG_CACHE"
        blood pkg fetch
        runHook postBuild
      '';
      installPhase = ''
        runHook preInstall
        # The git mirror differs between fetches and ffi-symbols is host
        # derived; the package trees and .ws/.tag/.git receipts remain.
        rm -rf $out/cache/git $out/cache/ffi-symbols
        runHook postInstall
      '';
      dontFixup = true;
      doCheck = false;
      outputHashMode = "recursive";
      outputHash = pkgCacheHash;
      inherit meta;
    };

  offlineSetup = pkgCache: ''
    export HOME=$TMPDIR
    export BLOOD_CACHE_DIR=$TMPDIR/blood-cache
    export BLOOD_PKG_CACHE=$TMPDIR/blood-pkgs
    export BLOOD_OFFLINE=1
    mkdir -p "$BLOOD_CACHE_DIR"
    ${lib.optionalString (pkgCache != null) ''
      rm -rf "$BLOOD_PKG_CACHE"
      cp -r ${pkgCache}/cache "$BLOOD_PKG_CACHE"
      chmod -R u+w "$BLOOD_PKG_CACHE"
    ''}
  '';

  mkBloodPackage =
    {
      pname,
      version ? "0.1.0",
      src,
      # Shorthand for the common single-program case; defaults to "<pname>.main".
      entry ? null,
      # Default: one program named pname with the entry above. For several
      # programs pass e.g. [ { name = "a"; entry = "app.a"; } ].
      programs ? [
        {
          name = pname;
          entry = if entry != null then entry else "${pname}.main";
        }
      ],
      # Recursive sha256 of the `blood pkg fetch` cache, printed by a
      # `lib.fakeHash` build. Leave null when package.lock has no dependencies.
      pkgCacheHash ? null,
      # Run `blood check`, `blood lint` (build) and `blood test` (check).
      doCheck ? true,
      doLint ? doCheck,
      # e.g. "wasm32-unknown-unknown" or "wasm32-wasip1"; null = host native.
      target ? null,
      # LLVM for clang/lld (and Blood's Linux native cc driver); defaults to
      # the LLVM this helper was built with (pkgs.llvmPackages). The flake's
      # lib.<system> entry point rebuilds the compiler for a chosen one.
      llvmPackages ? defaultLlvmPackages,
      clang ? null,
      lld ? llvmPackages.lld,
      extraNativeBuildInputs ? [ ],
      extraBuildInputs ? [ ],
      extraEnv ? { },
      meta ? { },
    }:
    let
      isWasm = isWasmTarget target;
      clangPkg = clangFor { inherit target clang llvmPackages; };
      # `blood test` always links a native test binary. On Linux a wasm build
      # uses clang-unwrapped, which has no crt* start files; tests use the slim
      # native driver instead (and no wasm linker).
      nativeClangPkg =
        if isWasm && stdenv.hostPlatform.isLinux then
          linuxNativeClang { inherit llvmPackages; }
        else
          clangPkg;
      # Drop Nix result symlinks (and .git, object files) so `nix build` followed
      # by `nix flake check` works with `src = ./.`.
      cleanSrc = if builtins.isPath src then lib.cleanSource src else src;
      pkgCache =
        if pkgCacheHash == null then
          null
        else
          mkPkgCache {
            inherit
              pname
              version
              pkgCacheHash
              meta
              ;
            src = src;
          };
      env = {
        BLOOD_CC = lib.getExe' clangPkg "clang";
        BLOOD_OFFLINE = "1";
      }
      // lib.optionalAttrs isWasm {
        BLOOD_WASM_LD = lib.getExe' lld "wasm-ld";
      }
      // extraEnv;
      defaultMode = if isWasm then "644" else "755";
      # A workspace member's folder often has its program's name, and Blood
      # does not write a program over a folder.
      setBuilt = p: ''
        built=${lib.escapeShellArg p.name}
        if [ -d "$built" ]; then built=$TMPDIR/blood-out/$built; fi
      '';
    in
    stdenv.mkDerivation {
      inherit
        pname
        version
        doCheck
        ;
      src = cleanSrc;
      inherit env;

      nativeBuildInputs = [
        blood
        clangPkg
      ]
      ++ lib.optional isWasm lld
      ++ lib.optional (isWasm && stdenv.hostPlatform.isLinux) nativeClangPkg
      ++ extraNativeBuildInputs;
      buildInputs = extraBuildInputs;

      dontConfigure = true;

      buildPhase = ''
        runHook preBuild
        ${offlineSetup pkgCache}
        ${lib.optionalString doCheck "blood check"}
        ${lib.optionalString doLint "blood lint"}
        ${lib.concatMapStringsSep "\n" (p: ''
          ${setBuilt p}
          mkdir -p "$(dirname "$built")"
          blood build ${lib.escapeShellArg p.entry} --release${
            lib.optionalString (target != null) " --target ${lib.escapeShellArg target}"
          } -o "$built"
        '') programs}
        runHook postBuild
      '';

      checkPhase = ''
        runHook preCheck
        ${offlineSetup pkgCache}
        export BLOOD_CC=${lib.escapeShellArg (lib.getExe' nativeClangPkg "clang")}
        unset BLOOD_WASM_LD
        blood test
        runHook postCheck
      '';

      installPhase = ''
        runHook preInstall
        ${lib.concatMapStringsSep "\n" (p: ''
          ${setBuilt p}
          install -Dm${p.mode or defaultMode} "$built" "$out/bin/${p.name}"
        '') programs}
        runHook postInstall
      '';

      passthru = {
        inherit pkgCache;
      };

      meta = {
        platforms = blood.meta.platforms;
        mainProgram = if programs == [ ] then pname else (builtins.head programs).name;
      }
      // meta;
    };

  mkBloodTest =
    {
      pname,
      version ? "0.1.0",
      src,
      pkgCacheHash ? null,
      target ? null,
      llvmPackages ? defaultLlvmPackages,
      clang ? null,
      lld ? llvmPackages.lld,
      testFlags ? [ ],
      extraNativeBuildInputs ? [ ],
      extraBuildInputs ? [ ],
      extraEnv ? { },
      meta ? { },
    }:
    let
      isWasm = isWasmTarget target;
      clangPkg = clangFor { inherit target clang llvmPackages; };
      nativeClangPkg =
        if isWasm && stdenv.hostPlatform.isLinux then
          linuxNativeClang { inherit llvmPackages; }
        else
          clangPkg;
      cleanSrc = if builtins.isPath src then lib.cleanSource src else src;
      pkgCache =
        if pkgCacheHash == null then
          null
        else
          mkPkgCache {
            inherit
              pname
              version
              pkgCacheHash
              meta
              ;
            src = src;
          };
      env = {
        BLOOD_CC = lib.getExe' clangPkg "clang";
        BLOOD_OFFLINE = "1";
      }
      // lib.optionalAttrs isWasm {
        BLOOD_WASM_LD = lib.getExe' lld "wasm-ld";
      }
      // extraEnv;
    in
    stdenv.mkDerivation {
      pname = "${pname}-test";
      inherit version env;
      src = cleanSrc;

      nativeBuildInputs = [
        blood
        clangPkg
      ]
      ++ lib.optional isWasm lld
      ++ lib.optional (isWasm && stdenv.hostPlatform.isLinux) nativeClangPkg
      ++ extraNativeBuildInputs;
      buildInputs = extraBuildInputs;

      dontConfigure = true;
      doCheck = true;

      buildPhase = ''
        runHook preBuild
        runHook postBuild
      '';

      checkPhase = ''
        runHook preCheck
        ${offlineSetup pkgCache}
        export BLOOD_CC=${lib.escapeShellArg (lib.getExe' nativeClangPkg "clang")}
        unset BLOOD_WASM_LD
        blood test ${lib.escapeShellArgs testFlags}
        runHook postCheck
      '';

      installPhase = ''
        runHook preInstall
        mkdir -p $out
        touch $out/test-passed
        runHook postInstall
      '';

      passthru = {
        inherit pkgCache;
      };

      meta = {
        platforms = blood.meta.platforms;
      }
      // meta;
    };

  mkShell =
    {
      packages ? [ ],
      # Include full clang + lld, BLOOD_WASM_LD and a `blood-wasm` helper so
      # wasm targets work (on Linux the default BLOOD_CC is the native driver).
      wasm ? true,
      # Opt-in: link the version-matched agent skill into the project on shell
      # entry (never outside a git root / directory with package.blood).
      installSkill ? false,
      llvmPackages ? defaultLlvmPackages,
      clang ? llvmPackages.clang-unwrapped,
      lld ? llvmPackages.lld,
      extraEnv ? { },
      shellHook ? "",
    }:
    let
      skillDir = "${skill}/share/skills/blood/blood";
      # A wasm-capable clang is the default everywhere; on Linux native builds
      # the slim packaged driver links the host's crt/gcc files correctly.
      nativeClang =
        if stdenv.hostPlatform.isLinux then
          linuxNativeClang {
            inherit llvmPackages;
            fallback = clang;
          }
        else
          clang;
      blood-wasm = pkgs.writeShellScriptBin "blood-wasm" ''
        export BLOOD_CC=${lib.escapeShellArg (lib.getExe' clang "clang")}
        export BLOOD_WASM_LD=${lib.escapeShellArg (lib.getExe' lld "wasm-ld")}
        exec ${lib.escapeShellArg (lib.getExe blood)} "$@"
      '';
      skillHook = lib.optionalString installSkill ''
        export BLOOD_SKILL_DIR=${lib.escapeShellArg skillDir}
        if [ "''${BLOOD_SKILL_INSTALL:-1}" != 0 ] && [ -z "''${CI:-}" ]; then
          ${lib.escapeShellArg (lib.getExe' skillInstall "blood-skill-install")} \
            || echo "blood: could not install the agent skill; run blood-skill-install" >&2
        fi
      '';
    in
    pkgs.mkShell {
      packages = [
        blood
        clang
        git
        cacert
        upgrade
      ]
      ++ lib.optional (stdenv.hostPlatform.isLinux && (blood.passthru ? cc)) nativeClang
      ++ lib.optional wasm lld
      ++ lib.optional wasm blood-wasm
      ++ packages;

      env = {
        BLOOD_CC = lib.getExe' nativeClang "clang";
        BLOOD_TOOLCHAIN = "local";
        BLOOD_GIT = lib.getExe git;
      }
      // lib.optionalAttrs wasm {
        BLOOD_WASM_LD = lib.getExe' lld "wasm-ld";
      }
      // extraEnv;

      shellHook = skillHook + shellHook;
    };

in
{
  inherit
    mkBloodPackage
    mkBloodTest
    mkShell
    ;
  # The skill packages, installer and project upgrader are also available from the lib.
  inherit
    skill
    skillUpstream
    skillInstall
    upgrade
    ;
}
