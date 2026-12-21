{
  lib,
  inputs,
  ...
}:
let
  cliproxy = import ../shared/cliproxy-base-url.nix;
  cliproxyBaseUrl = cliproxy.baseUrl inputs.host;
in
{
  # Tailscale-enrolled managed hosts talk to CLIProxyAPI over loopback on beskar
  # or through the local failover proxy (127.0.0.1:8318 -> tailnet primary with
  # public fallback) so long turns avoid Cloudflare's 100s 524 cap while
  # staying resilient to tailnet/primary outages.
  home.sessionVariables = lib.mkIf (cliproxyBaseUrl != cliproxy.publicBaseUrl) {
    CLIPROXY_BASE_URL = cliproxyBaseUrl;
  };

  # Template config - the service wrapper injects secrets and writes to config.yaml
  home.file.".cli-proxy-api/config.template.yaml" = {
    source = ./config.template.yaml;
  };
  # Example config - required by cliproxyapi's object-backed config bootstrap
  home.file.".cli-proxy-api/config.example.yaml" = {
    source = ./config.template.yaml;
  };
}
