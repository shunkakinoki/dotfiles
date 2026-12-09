# Canonical CLIProxyAPI origin per host.
#
# Public clients route through https://cliproxy.shunkakinoki.com behind
# Cloudflare Tunnel, which enforces a hard 100-second origin response timeout
# (HTTP 524) before response headers arrive on slow reasoning or retry turns.
#
# Tailscale-enrolled managed hosts share the tailnet with beskar, which already
# serves CLIProxyAPI on loopback (127.0.0.1:8317) and over Tailscale HTTPS
# (https://beskar.tail950b36.ts.net:8317 via tailscale serve). Routing managed
# hosts directly over loopback/tailnet avoids Cloudflare 524 timeouts while
# leaving committed templates and non-tailnet hosts (e.g. pod/CI) unchanged.
let
  publicBaseUrl = "https://cliproxy.shunkakinoki.com";
  beskarLoopbackUrl = "http://127.0.0.1:8317";
  beskarTailnetUrl = "https://beskar.tail950b36.ts.net:8317";

  baseUrl =
    host:
    if host.isBeskar or false then
      beskarLoopbackUrl
    else if
      (host.isKyber or false)
      || (host.isKamino or false)
      || (host.isAndor or false)
      || (host.isMatic or false)
      || (host.isGalactica or false)
      || (host.isViper or false)
    then
      beskarTailnetUrl
    else
      publicBaseUrl;

  rewriteFile =
    {
      host,
      name,
      src,
      ...
    }:
    let
      target = baseUrl host;
    in
    if target == publicBaseUrl then
      src
    else
      builtins.toFile name (builtins.replaceStrings [ publicBaseUrl ] [ target ] (builtins.readFile src));
in
{
  inherit
    publicBaseUrl
    beskarLoopbackUrl
    beskarTailnetUrl
    baseUrl
    rewriteFile
    ;
}
