# Canonical CLIProxyAPI origin per host.
#
# Public clients route through https://cliproxy.shunkakinoki.com behind
# Cloudflare Tunnel, which enforces a hard 100-second origin response timeout
# (HTTP 524) before response headers arrive on slow reasoning or retry turns.
#
# Tailscale-enrolled managed hosts share the tailnet with beskar, which serves
# CLIProxyAPI on loopback (127.0.0.1:8317) and over Tailscale HTTPS
# (https://beskar.tail950b36.ts.net:8317 via tailscale serve). Non-beskar
# managed hosts route through a local Caddy failover proxy on 127.0.0.1:8318
# that prefers beskar over Tailscale (avoiding Cloudflare's 100s 524 cap) and
# fails over to https://cliproxy.shunkakinoki.com in under 5s if beskar is
# unreachable. Committed templates and non-tailnet hosts stay on publicBaseUrl.
let
  publicBaseUrl = "https://cliproxy.shunkakinoki.com";
  beskarLoopbackUrl = "http://127.0.0.1:8317";
  beskarTailnetUrl = "https://beskar.tail950b36.ts.net:8317";
  localFailoverUrl = "http://127.0.0.1:8318";

  usesLocalFailoverProxy =
    host:
    !(host.isBeskar or false)
    && (
      (host.isKyber or false)
      || (host.isKamino or false)
      || (host.isAndor or false)
      || (host.isMatic or false)
      || (host.isGalactica or false)
      || (host.isViper or false)
    );

  baseUrl =
    host:
    if host.isBeskar or false then
      beskarLoopbackUrl
    else if usesLocalFailoverProxy host then
      localFailoverUrl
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
    localFailoverUrl
    usesLocalFailoverProxy
    baseUrl
    rewriteFile
    ;
}
