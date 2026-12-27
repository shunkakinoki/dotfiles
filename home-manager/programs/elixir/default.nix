{ pkgs, ... }:
{
  home.packages = with pkgs; [
    beamPackages.elixir
    beamPackages.elixir-ls
    beamPackages.erlang
  ];
}
