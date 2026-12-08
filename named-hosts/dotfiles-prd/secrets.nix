# Only trusted unfiltered hosts hold read-only Doppler dotfiles/prd service tokens.
# Worker hosts (beskar, kamino1..6) never receive Doppler tokens; kyber pushes
# host-filtered .env files to them over non-interactive SSH. Personal workstation
# matic remains strictly pull-only via its own agenix token.
let
  keys = import ../pubkeys.nix;
  hosts = [
    "kyber"
    "matic"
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
