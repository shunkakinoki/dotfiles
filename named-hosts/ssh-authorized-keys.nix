let
  publicKeys = import ./pubkeys.nix;
  keysFor = names: map (name: publicKeys.${name}) names;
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
  coordinatorPeersOf = host: keysFor (builtins.filter (name: name != host) coordinatorHosts);
in
{
  # Restrict personal workstations and Beskar ingress to coordinator keys so a
  # compromised Kamino worker cannot pivot laterally via SSH.
  beskar = coordinatorPeersOf "beskar";
  galactica = coordinatorPeersOf "galactica";
  # galactica has no access to kyber; kamino1-10 remain authorized for live
  # fleet sync and conductor status reporting into kyber.
  kyber =
    keysFor (builtins.filter (name: name != "kyber" && name != "galactica") fleetHosts)
    ++ keysFor ciWorkerHosts;
  matic = coordinatorPeersOf "matic";
  # One file serves every Kamino host, so it lists the whole fleet.
  kamino = keysFor fleetHosts;
}
