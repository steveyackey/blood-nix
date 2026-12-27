# `devenv shell`: a shell for working with Blood.
#
# `blood` is the release compiler wrapped for Nix by nix/blood.nix; clang is
# what it calls to compile and link the programs it builds.
{ pkgs, lib, ... }:
let
  blood = pkgs.callPackage ./nix/blood.nix { };
  clang = pkgs.llvmPackages.clang;
in
{
  packages = [
    blood
    clang
    pkgs.git
    pkgs.nixfmt
  ];

  env.BLOOD_CC = lib.getExe clang;

  enterShell = ''
    blood --version
  '';

  enterTest = ''
    blood --version
    clang --version
  '';
}
