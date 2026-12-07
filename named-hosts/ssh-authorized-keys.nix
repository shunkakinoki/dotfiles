let
  publicKeys = import ./pubkeys.nix;
  keysFor = names: map (name: publicKeys.${name}) names;
  # Personal workstations are the root of trust: servers must never SSH into them.
  personalWorkstations = [
    "galactica"
    "matic"
  ];
  # Personal workstations and ingress/control-plane coordinators.
  coordinatorHosts = [
    "beskar"
    "galactica"
    "kyber"
    "matic"
  ];
  fleetHosts =
    coordinatorHosts
    ++ map (number: "kamino${toString number}") (builtins.genList (index: index + 1) 7);
  # kamino8-10 run CI jobs, so only kyber accepts their keys.
  ciWorkerHosts = [
    "kamino8"
    "kamino9"
    "kamino10"
  ];
  workstationPeersOf = host: keysFor (builtins.filter (name: name != host) personalWorkstations);
in
{
  # One-way trust from personal workstations into servers: beskar accepts only
  # personal workstations (galactica, matic), and personal workstations accept
  # only each other so no compromised server can pivot back into a laptop.
  beskar = keysFor personalWorkstations;
  galactica = workstationPeersOf "galactica";
  # galactica has no access to kyber; kamino1-10 remain authorized for live
  # fleet sync and conductor status reporting into kyber.
  kyber =
    keysFor (builtins.filter (name: name != "kyber" && name != "galactica") fleetHosts)
    ++ keysFor ciWorkerHosts;
  matic = workstationPeersOf "matic";
  # One file serves every Kamino host, so it lists the whole fleet.
  kamino = keysFor fleetHosts;
}
