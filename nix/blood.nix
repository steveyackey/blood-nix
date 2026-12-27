# The Blood compiler, from its release archives, pinned by hash;
# `scripts/update-blood.py` / `nix run .#update` moves it to another release. The binary must stay
# byte-identical and be started as itself, because its precompiled std-store
# refuses any other compiler: so on Linux it is neither patched nor handed to
# a loader, but runs where /lib holds the loader it asks for.
#
# What it calls is clang, on LLVM code, once per batch and once to link. Clang
# as nixpkgs ships it brings 2 GB (static libraries, gcc, Python, tools), so
# `cc` below is the driver with its two libraries, gcc's start files and lld.
{
  lib,
  stdenv,
  stdenvNoCC,
  fetchurl,
  runCommand,
  writeShellScript,
  runtimeShell,
  makeWrapper,
  patchelf,
  removeReferencesTo,
  bubblewrap,
  cacert,
  coreutils,
  gitMinimal,
  llvmPackages,
  zlib,
  libffi,
  libxml2,
  writeShellApplication,
  gawk,
  gnused,
  gnugrep,
}:
let
  release = builtins.fromJSON (builtins.readFile ./blood-release.json);
  version = release.version;
  archive =
    release.assets.${stdenv.hostPlatform.system}
      or (throw "blood: no release archive for ${stdenv.hostPlatform.system}");
  meta = {
    description = "A stupidly fast language for building anything";
    longDescription = ''
      Blood is a general-purpose, statically typed, compiled programming
      language with compile-time ownership checking, structured concurrency
      and batteries-included standard library and packages.
    '';
    homepage = "https://github.com/anomalyco/blood";
    license = lib.licenses.mit;
    changelog = "https://github.com/anomalyco/blood/releases/tag/v${version}";
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
    platforms = builtins.attrNames release.assets;
    mainProgram = "blood";
  };
  toolchain = stdenvNoCC.mkDerivation {
    pname = "blood";
    inherit version;
    src = fetchurl {
      url = "https://github.com/anomalyco/blood/releases/download/v${version}/blood-${version}-${archive.host}.tar.gz";
      hash = archive.hash;
    };
    sourceRoot = ".";
    dontConfigure = true;
    dontBuild = true;
    nativeBuildInputs = lib.optional stdenv.hostPlatform.isDarwin makeWrapper;
    # Stripping or signing it again would make it another compiler.
    dontFixup = true;
    # The std-store must stay beside the binary, mtimes included.
    installPhase = ''
      mkdir -p $out/libexec/blood $out/bin $out/share/doc/blood
      cp -a blood std-store share $out/libexec/blood/
      if [ -e blood-dev ]; then cp -a blood-dev $out/libexec/blood/; fi
      cp -a LICENSE README.md THIRD-PARTY-NOTICES.md UNICODE-LICENSE.txt $out/share/doc/blood/
    ''
    + lib.optionalString stdenv.hostPlatform.isDarwin ''
      makeWrapper $out/libexec/blood/blood $out/bin/blood \
        --set-default BLOOD_TOOLCHAIN local
      if [ -e $out/libexec/blood/blood-dev ]; then
        makeWrapper $out/libexec/blood/blood-dev $out/bin/blood-dev
      fi
      mkdir -p $out/share/blood
      ln -s $out/libexec/blood/share/skill $out/share/blood/skill
      if [ -d $out/libexec/blood/share/guide ]; then
        ln -s $out/libexec/blood/share/guide $out/share/blood/guide
      fi
      ln -s $out/libexec/blood/share/migrations $out/share/blood/migrations
    '';
    passthru = {
      skill = skill.blood-skill-nix;
      skillUpstream = skill.blood-skill;
      skillInstall = skill.blood-skill-install;
    }
    // lib.optionalAttrs stdenv.hostPlatform.isLinux {
      inherit cc;
    };
    inherit meta;
  };
  skill = import ./skill.nix {
    inherit
      lib
      runCommand
      writeShellApplication
      gawk
      gnused
      gnugrep
      coreutils
      toolchain
      version
      ;
  };
  loader = baseNameOf stdenv.cc.bintools.dynamicLinker;
  # The path written into the compiler.
  fhsLoader =
    {
      aarch64-linux = "/lib/${loader}";
      x86_64-linux = "/lib64/${loader}";
    }
    .${stdenv.hostPlatform.system};
  gcc = stdenv.cc.cc;
  libc = stdenv.cc.libc;
  clang = llvmPackages.clang-unwrapped;
  llvm = llvmPackages.libllvm;

  cc =
    runCommand "blood-cc-${clang.version}"
      {
        nativeBuildInputs = [
          patchelf
          removeReferencesTo
        ];
        # Any of these back in would undo the point of this.
        disallowedReferences = [
          llvmPackages.lld
          llvmPackages.lld.lib
          clang
          clang.lib
          llvm
          llvm.lib
          gcc
        ];
        passthru = { inherit clang; };
      }
      ''
        mkdir -p $out/bin $out/lib/clang $out/gcc $out/libexec
        major=${lib.versions.major clang.version}
        cp -L ${clang}/bin/clang-$major $out/libexec/clang
        for so in $(patchelf --print-needed $out/libexec/clang); do
          for from in ${clang.lib}/lib ${llvm.lib}/lib; do
            if [ -e $from/$so ]; then cp -L $from/$so $out/lib/$so; fi
          done
        done
        # It links in a third of GNU ld's time, and what is shipped is linked with it too
        # (./blood-apps.nix). Around it nixpkgs' own script for ld, which writes the run path.
        cp -L ${llvmPackages.lld}/bin/lld $out/libexec/ld.lld
        for so in $(patchelf --print-needed $out/libexec/ld.lld); do
          if [ ! -e $out/lib/$so ] && [ -e ${llvmPackages.lld.lib}/lib/$so ]; then cp -L ${llvmPackages.lld.lib}/lib/$so $out/lib/$so; fi
        done
        substitute ${stdenv.cc.bintools}/bin/ld $out/libexec/ld \
          --replace-fail ${stdenv.cc.bintools.bintools}/bin/ld $out/libexec/ld.lld
        chmod +x $out/libexec/ld
        cp ${gcc}/lib/gcc/*/*/crt*.o ${gcc}/lib/gcc/*/*/libgcc*.a $out/gcc/
        # For the C that a package brings along (scootpam/converse.c).
        cp -r ${clang.lib}/lib/clang/$major $out/lib/clang/
        chmod -R u+w $out
        for f in $out/libexec/clang $out/libexec/ld.lld $out/lib/*.so*; do
          patchelf --set-rpath ${
            lib.makeLibraryPath [
              (placeholder "out")
              gcc.lib
              zlib
              libffi
              libxml2
              libc
            ]
          } $f
          remove-references-to -t ${clang} -t ${clang.lib} -t ${llvm} -t ${llvm.lib} \
            -t ${llvmPackages.lld} -t ${llvmPackages.lld.lib} $f
        done
        cat > $out/bin/clang <<'END'
        #!${runtimeShell}
        # Blood asks these two with every link, the second before and after it: 8 ms each. All that
        # we link with is fixed here, but for LIBRARY_PATH. Clang would also name folders of the machine, such as
        # /lib, if they are there; the answers leave them out. What else clang heeds, it answers itself.
        asked=
        case "$*" in
          "-v --target=${stdenv.hostPlatform.config}") asked=version ;;
          "-### -v --target=${stdenv.hostPlatform.config} -o /dev/null /dev/null") asked=linker ;;
        esac
        if [ -n "$asked" ] && [ -e @out@/libexec/$asked ] &&
          [ -z "$COMPILER_PATH$CCC_OVERRIDE_OPTIONS$CLANG_CONFIG_FILE_SYSTEM_DIR$CLANG_CONFIG_FILE_USER_DIR$CLANG_NO_DEFAULT_CONFIG" ]; then
          case ":$LIBRARY_PATH:" in
            ::) dirs= ;;
            *::* | *[!A-Za-z0-9/:._+-]*) asked= ;;
            *) dirs="\"-L''${LIBRARY_PATH//:/\" \"-L}\" " ;;
          esac
          if [ -n "$asked" ]; then
            IFS= read -rd "" text < @out@/libexec/$asked
            printf %s "''${text/@dirs@/$dirs}" >&2
            exit 0
          fi
        fi
        file=
        for word in "$@"; do
          case $word in
            -c) exec @out@/libexec/clang -resource-dir @out@/lib/clang/${lib.versions.major clang.version} -idirafter ${lib.getDev libc}/include -Wno-unused-command-line-argument "$@" ;;
            -*) ;;
            *) file=1 ;;
          esac
        done
        # Only asked something, as by Blood's `clang -v --target=...`. -Wl, below counts as a file: clang would
        # link, fail, and Blood would keep no verdict of a test that links a library (0.0.24).
        [ -n "$file" ] || exec @out@/libexec/clang "$@"
        exec @out@/libexec/clang -B@out@/gcc -B${libc}/lib -L@out@/gcc -L${lib.getLib gcc}/lib -L${libc}/lib \
          --ld-path=@out@/libexec/ld \
          -Wl,-dynamic-linker=${stdenv.cc.bintools.dynamicLinker} "$@"
        END
        substituteInPlace $out/bin/clang --replace-fail @out@ $out
        chmod +x $out/bin/clang
        $out/bin/clang -v
        # What clang answers to the two questions above, written down by itself, and compared.
        ask() { LIBRARY_PATH=$1 $out/bin/clang "''${@:2}" 2>&1; }
        version=(-v --target=${stdenv.hostPlatform.config})
        linker=('-###' -v --target=${stdenv.hostPlatform.config} -o /dev/null /dev/null)
        ask "" "''${version[@]}" > version
        ask @dirs@ "''${linker[@]}" | sed 's/"-L@dirs@" /@dirs@/' > linker
        grep -qF @dirs@ linker
        for dirs in "" /a /a:/b.c/d-1:/a; do ask "$dirs" "''${version[@]}"; ask "$dirs" "''${linker[@]}"; done > by-clang
        cp version linker $out/libexec/
        for dirs in "" /a /a:/b.c/d-1:/a; do ask "$dirs" "''${version[@]}"; ask "$dirs" "''${linker[@]}"; done > by-hand
        cmp by-clang by-hand
        # Its own headers and glibc's, as a package's C asks for them.
        printf '#include <stddef.h>\n#include <stdlib.h>\nint main(void) { return 0; }\n' > probe.c
        $out/bin/clang -c probe.c -o probe.o
        $out/bin/clang probe.o -o probe && ./probe
      '';

  # Everything stays where it is but for /lib and /lib64. So a program of a
  # system like Ubuntu finds no library in there but glibc's, and Blood would
  # take /usr/bin/git before any on PATH.
  run = writeShellScript "blood" ''
    export BLOOD_CC=${"$"}{BLOOD_CC:-${cc}/bin/clang} BLOOD_GIT=${"$"}{BLOOD_GIT:-${gitMinimal}/bin/git} BLOOD_TOOLCHAIN=${"$"}{BLOOD_TOOLCHAIN:-local}
    [ -e /etc/ssl/certs/ca-certificates.crt ] || export GIT_SSL_CAINFO=${"$"}{GIT_SSL_CAINFO:-${cacert}/etc/ssl/certs/ca-bundle.crt}
    binds=()
    for dir in /*; do
      case $dir in
        /lib | /lib64 | /proc | /dev) ;;
        *) if [ -L "$dir" ]; then
             binds+=(--symlink "$(${coreutils}/bin/readlink "$dir")" "$dir")
           else
             binds+=(--bind "$dir" "$dir")
           fi ;;
      esac
    done
    # With an lld in sight Blood links with that one, not with the script of `cc`
    # that writes the run path. An lld from outside would not start in here either.
    IFS=:
    for dir in $PATH /usr/bin /usr/local/bin /usr/lib/llvm-*/bin; do
      for lld in "$dir"/ld.lld*; do
        [ ! -f "$lld" ] || binds+=(--ro-bind /dev/null "$(${coreutils}/bin/readlink -e "$lld")")
      done
    done
    unset IFS
    # On NixOS nobody can write to the store, and our programs trust a font there
    # to stay as it is. Elsewhere only Nix itself does: the same is true in here.
    [ -w /nix/store ] || binds+=(--ro-bind /nix/store /nix/store)
    exec ${bubblewrap}/bin/bwrap "${"$"}{binds[@]}" \
      --dev-bind /dev /dev --proc /proc \
      --symlink ${libc}/lib/${loader} ${fhsLoader} \
      --die-with-parent \
      ${toolchain}/libexec/blood/blood "$@"
  '';
in
if stdenv.hostPlatform.isDarwin then
  toolchain
else
  runCommand "blood-${version}"
    {
      inherit version meta;
      pname = "blood";
      passthru = {
        inherit cc toolchain;
        skill = skill.blood-skill-nix;
        skillUpstream = skill.blood-skill;
        skillInstall = skill.blood-skill-install;
      };
    }
    ''
      mkdir -p $out/bin $out/share/blood $out/share/doc/blood
      ln -s ${run} $out/bin/blood
      if [ -e ${toolchain}/libexec/blood/blood-dev ]; then
        ln -s ${toolchain}/libexec/blood/blood-dev $out/bin/blood-dev
      fi
      # The agent skill of this very version.
      ln -s ${toolchain}/libexec/blood/share/skill $out/share/blood/skill
      if [ -d ${toolchain}/libexec/blood/share/guide ]; then
        ln -s ${toolchain}/libexec/blood/share/guide $out/share/blood/guide
      fi
      ln -s ${toolchain}/libexec/blood/share/migrations $out/share/blood/migrations
      ln -s ${toolchain}/share/doc/blood/* $out/share/doc/blood/
    ''
