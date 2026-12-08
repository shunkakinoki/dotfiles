let
  keys = import ../pubkeys.nix;
  hosts = [
    "beskar"
    "kyber"
  ];
in
builtins.listToAttrs (
  builtins.map (host: {
    name = "keys/${host}.age";
    value.publicKeys = [
      keys.galactica
      keys.${host}
    ];
  }) hosts
)
