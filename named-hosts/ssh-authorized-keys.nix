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
  kaminoFleetHosts = map (number: "kamino${toString number}") (builtins.genList (index: index + 1) 7);
  fleetHosts = coordinatorHosts ++ kaminoFleetHosts;
  # kamino8-10 run CI jobs; keep them bidirectional with beskar and kyber.
  ciWorkerHosts = [
    "kamino8"
    "kamino9"
    "kamino10"
  ];
  kaminoHosts = kaminoFleetHosts ++ ciWorkerHosts;
  workstationPeersOf = host: keysFor (builtins.filter (name: name != host) personalWorkstations);
in
{
  # beskar accepts personal workstations plus Kamino workers (bidirectional with kamino),
  # while personal workstations accept only each other so no server can pivot into a laptop.
  beskar = keysFor (personalWorkstations ++ kaminoHosts);
  galactica = workstationPeersOf "galactica";
  # galactica has no access to kyber; kamino1-10 remain authorized for live
  # fleet sync and conductor status reporting into kyber.
  kyber =
    keysFor (builtins.filter (name: name != "kyber" && name != "galactica") fleetHosts)
    ++ keysFor ciWorkerHosts;
  matic = workstationPeersOf "matic";
  # One file serves every Kamino host, so it lists coordinators and all Kamino workers.
  kamino = keysFor (fleetHosts ++ ciWorkerHosts);
}
