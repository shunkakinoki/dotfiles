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
  tailnetPortUrlFor = name: port: "https://${name}.tail950b36.ts.net:${toString port}";
  tailnetUrlFor = name: tailnetPortUrlFor name 8317;
  beskarTailnetUrl = tailnetUrlFor "beskar";
  kyberTailnetUrl = tailnetUrlFor "kyber";
  kaminoProxyReplicaNames = [
    "kamino1"
    "kamino2"
    "kamino3"
    "kamino4"
    "kamino5"
    "kamino6"
  ];
  kamino1TailnetUrl = tailnetUrlFor "kamino1";
  proxyReplicaNames = [
    "beskar"
    "kyber"
  ]
  ++ kaminoProxyReplicaNames;
  allReplicaTailnetUrls = map tailnetUrlFor proxyReplicaNames;
  localFailoverUrl = "http://127.0.0.1:8318";
  boundlessAccountConcurrencyCap = 24;
  boundlessGateLocalUrl = "http://127.0.0.1:8319/v1";
  boundlessGateCentralUrl = "${tailnetPortUrlFor "beskar" 8319}/v1";
  surplusGateLocalUrl = "http://127.0.0.1:8320";

  isKaminoProxyReplica =
    host: (host.isKamino or false) && builtins.elem (host.nodeName or "") kaminoProxyReplicaNames;

  isProxyReplica =
    host: (host.isBeskar or false) || (host.isKyber or false) || isKaminoProxyReplica host;

  isBoundlessGateHost = host: host.isBeskar or false;

  boundlessGateUpstreamUrl =
    host: if isBoundlessGateHost host then boundlessGateLocalUrl else boundlessGateCentralUrl;

  selfTailnetUrl =
    host:
    if host.isBeskar or false then
      beskarTailnetUrl
    else if host.isKyber or false then
      kyberTailnetUrl
    else if isKaminoProxyReplica host then
      tailnetUrlFor host.nodeName
    else
      null;

  usesLocalFailoverProxy =
    host:
    !(host.isBeskar or false)
    && (
      (host.isKyber or false)
      || (host.isKamino or false)
      || (host.isAndor or false)
      || (host.isGalactica or false)
      || (host.isViper or false)
    );

  # Caddy reverse_proxy requires all upstreams in one directive to share a single
  # scheme, so replica hosts reference their own Tailscale Serve HTTPS endpoint
  # rather than http://127.0.0.1:8317. beskar stays first because it is the sole
  # OAuth custody host; non-beskar replicas fall back to themselves before peers.
  failoverUpstreams =
    host:
    let
      selfUrl = selfTailnetUrl host;
      nonBeskarReplicas = builtins.filter (url: url != beskarTailnetUrl) allReplicaTailnetUrls;
      orderedReplicas =
        if selfUrl != null && selfUrl != beskarTailnetUrl then
          [
            beskarTailnetUrl
            selfUrl
          ]
          ++ builtins.filter (url: url != selfUrl) nonBeskarReplicas
        else
          allReplicaTailnetUrls;
    in
    orderedReplicas ++ [ publicBaseUrl ];

  endpoints =
    host:
    if isProxyReplica host then
      let
        selfUrl = selfTailnetUrl host;
      in
      [ beskarLoopbackUrl ] ++ builtins.filter (url: url != selfUrl) allReplicaTailnetUrls
    else if usesLocalFailoverProxy host then
      allReplicaTailnetUrls
    else
      [ ];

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
    kyberTailnetUrl
    kamino1TailnetUrl
    kaminoProxyReplicaNames
    proxyReplicaNames
    allReplicaTailnetUrls
    localFailoverUrl
    boundlessAccountConcurrencyCap
    boundlessGateLocalUrl
    boundlessGateCentralUrl
    surplusGateLocalUrl
    isBoundlessGateHost
    boundlessGateUpstreamUrl
    isProxyReplica
    usesLocalFailoverProxy
    failoverUpstreams
    endpoints
    baseUrl
    rewriteFile
    ;
}
