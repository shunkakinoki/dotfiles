{ pkgs, ... }:
{
  home.packages = with pkgs; [
    dashboard-linter
    gcx
    grafana-alloy
    grafana-loki
  ];
}
