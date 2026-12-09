let
  publicKeys = import ./pubkeys.nix;
  keysFor = names: map (name: publicKeys.${name}) names;
  coordinatorHosts = [
    "beskar"
    "galactica"
    "kyber"
    "matic"
  ];
  kaminoHosts = map (number: "kamino${toString number}") (builtins.genList (index: index + 1) 10);
  allHosts = coordinatorHosts ++ kaminoHosts;
  peerKeysOf = host: keysFor (builtins.filter (name: name != host) allHosts);
in
{
  # Bidirectional SSH trust across all declared fleet machines.
  beskar = peerKeysOf "beskar";
  galactica = peerKeysOf "galactica";
  kyber = peerKeysOf "kyber";
  matic = peerKeysOf "matic";
  # One file serves every Kamino host, so it lists every declared fleet host.
  kamino = keysFor allHosts;
}
