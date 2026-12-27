# Blood editor support, built with the packaged compiler.
#
# editors/nvim and editors/zed are vendored verbatim from anomalyco/blood
# 340ffbaa0d4cc0004f39947a60f9970395720d49 (MIT). The tree-sitter parser comes
# from the generated-parser mirror; keep the rev in sync with
# editors/zed/extension.toml's [grammars.blood].rev.
{
  pkgs,
  blood,
}:
let
  inherit (pkgs) lib;

  blood-grammar = pkgs.tree-sitter.buildGrammar {
    language = "blood";
    version = "0.1.0";
    src = pkgs.fetchFromGitHub {
      owner = "anomalyco";
      repo = "tree-sitter-blood";
      rev = "53868306130cb4039580b2d12bf9d57684f93ab8";
      hash = "sha256-5QUow1++wPsIuoDDuCIO/WQfLENPzgGqlgAFRE8BxIc=";
    };
    meta.homepage = "https://github.com/anomalyco/tree-sitter-blood";
  };

  # ftdetect/, ftplugin/, indent/, lua/, queries/ for Neovim.
  blood-nvim = pkgs.vimUtils.buildVimPlugin {
    pname = "blood-nvim";
    version = "${blood.version}";
    src = ../editors/nvim;
  };

  # Wraps blood-grammar as a Neovim plugin: parser/blood.so + queries/blood/*.scm.
  blood-grammar-plugin = pkgs.neovimUtils.grammarToPlugin blood-grammar;

  # Self-contained Neovim: ftdetect, highlighting, folds and `blood lsp`.
  neovim-blood = pkgs.neovim.override {
    configure = {
      packages.main.start = [
        blood-nvim
        blood-grammar-plugin
      ];
      customLuaRC = builtins.readFile ./nvim-init.lua;
    };
    # `blood lsp` is found without the caller's PATH. (wrapperArgs would be
    # escaped as a single argument by the legacy wrapper, so use this string.)
    extraMakeWrapperArgs = "--prefix PATH : ${lib.makeBinPath [ blood ]}";
  };

  # Stable path to pick in Zed: "zed: install dev extension" -> this directory.
  zed-blood-extension = pkgs.runCommand "blood-zed-extension-${blood.version}" { } ''
    mkdir -p "$out/share/zed/extensions/blood"
    cp -r ${../editors/zed}/. "$out/share/zed/extensions/blood/"
  '';
in
{
  inherit
    blood-grammar
    blood-nvim
    blood-grammar-plugin
    neovim-blood
    zed-blood-extension
    ;
}
