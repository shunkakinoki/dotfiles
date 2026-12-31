let
  isHost = name: builtins.getEnv "HOSTNAME" == name || builtins.getEnv "HOST" == name;
  k3sHosts = {
    andor = {
      clusterName = "andor";
      maxPods = 110;
      tailscaleDns = "andor.tail950b36.ts.net";
      tlsSans = [ "andor.tail950b36.ts.net" ];
      workloadProfile = "external-api";
    };
    kyber = {
      clusterName = "kyber";
      maxPods = 300;
      tailscaleDns = "kyber.tail950b36.ts.net";
      tlsSans = [
        "100.72.158.65"
        "kyber.tail950b36.ts.net"
      ];
      workloadProfile = "full-platform";
    };
  };
in
rec {
  isAndor = isHost "andor";

  isKyber = isHost "kyber";

  # Root-managed Ubuntu worker host
  isKamino = isHost "kamino";

  # Ubuntu T3 Code server that also runs fleet lanes
  isBeskar = isHost "beskar";

  isGalactica = isHost "galactica";

  # Detect if running on matic (Framework 13)
  isMatic = isHost "matic";

  # Detect if running on viper (VM)
  isViper = isHost "viper";

  # Detect if running on RunPod GPU cloud host
  isPod = isHost "pod";

  # Independent single-node k3s servers. Workload selection remains GitOps-owned.
  k3sHostConfigs = k3sHosts;
  isK3sServer = isAndor || isKyber;
  k3s =
    if isAndor then
      k3sHosts.andor
    else if isKyber then
      k3sHosts.kyber
    else
      null;

  # Takes the host instead of reading the flags above: named hosts override them.
  isHeadlessServer =
    host:
    (host.isKyber or false)
    || (host.isBeskar or false)
    || (host.isKamino or false)
    || (host.isAndor or false)
    || (host.isPod or false);

  # Desktop machines with GUI - default false, override in named-hosts
  isDesktop = false;

  # Crabbox-only CI worker that runs no agent services; set in named-hosts
  isCiBox = false;

  # Install language server packages
  isDev = true;

  # Get the node name for OpenClaw remote mode
  # Falls back to "unknown" if no hostname is detected
  nodeName =
    if isAndor then
      "andor"
    else if isKyber then
      "kyber"
    else if isKamino then
      "kamino"
    else if isGalactica then
      "galactica"
    else if isMatic then
      "matic"
    else if isViper then
      "viper"
    else
      "unknown";
}
