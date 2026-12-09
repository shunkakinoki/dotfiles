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
  # Fleet Linux hosts talk directly to beskar's CLIProxyAPI over loopback or
  # Tailscale HTTPS so long-running turns do not hit Cloudflare's 100s 524 cap.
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
