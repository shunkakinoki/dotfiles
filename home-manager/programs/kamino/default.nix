{ lib, pkgs, ... }:
let
  fleet = import ../../../named-hosts/kamino/fleet.nix { };
  tunnelMappings = builtins.fromJSON (builtins.readFile ../../../kamino-tunnels.json);
  allowedModelFamilies = [
    "haiku"
    "sonnet"
    "opus"
    "fable"
  ];
  validatedTunnelMappings =
    assert builtins.all (
      entry: !(entry ? model_family) || builtins.elem entry.model_family allowedModelFamilies
    ) tunnelMappings;
    tunnelMappings;
  machineRouting =
    machine:
    let
      matches = builtins.filter (
        entry: entry ? host && entry.host == machine.name && entry ? model_family
      ) validatedTunnelMappings;
    in
    if matches == [ ] then { } else { inherit (builtins.head matches) model_family; };
  inventory = pkgs.writeText "kamino-fleet.json" (
    builtins.toJSON (
      fleet
      // {
        machines = map (machine: machine // machineRouting machine) fleet.machines;
      }
    )
  );
  shortcuts = lib.concatMap (
    machine:
    let
      # Tailscale SSH defaults to the local username, which the tailnet policy
      # rejects; the fleet only grants root.
      target = "${machine.user}@${machine.name}";
    in
    [
      {
        inherit (machine) name;
        body = "tailscale ssh ${target} $argv";
        description = "SSH to ${machine.name} with Tailscale SSH";
      }
      {
        name = "${machine.name}d";
        body = ''tailscale ssh ${target} -t "tmux new-session -A -s desktop"'';
        description = "Attach to ${machine.name} tmux desktop session";
      }
      {
        name = "${machine.name}h";
        body = "herdr --remote ${machine.name} $argv";
        description = "Attach to Herdr on ${machine.name}";
      }
      {
        name = "${machine.name}m";
        body = ''tailscale ssh ${target} -t "tmux new-session -A -s mobile"'';
        description = "Attach to ${machine.name} tmux mobile session";
      }
      {
        name = "${machine.name}z";
        body = ''tailscale ssh ${target} -t "zellij attach -c desktop"'';
        description = "Attach to ${machine.name} Zellij desktop session";
      }
    ]
  ) fleet.machines;
in
{
  home.shellAliases = builtins.listToAttrs (
    map (machine: {
      inherit (machine) name;
      value = "tailscale ssh ${machine.user}@${machine.name}";
    }) fleet.machines
  );

  programs.fish = {
    shellAbbrs = builtins.listToAttrs (
      map (shortcut: lib.nameValuePair shortcut.name "_${shortcut.name}_function") shortcuts
    );
    functions = builtins.listToAttrs (
      map (
        shortcut:
        lib.nameValuePair "_${shortcut.name}_function" {
          inherit (shortcut) body description;
        }
      ) shortcuts
    );
  };

  programs.ssh.settings = builtins.listToAttrs (
    map (machine: {
      inherit (machine) name;
      value = {
        HostName = machine.hostname;
        User = machine.user;
        # Tailscale SSH performs identity and host-key verification through
        # the tailnet; ordinary key-based SSH is not the managed default.
        StrictHostKeyChecking = "yes";
        IdentityFile = lib.mkForce [ "/etc/ssh/ssh_host_ed25519_key" ];
        IdentitiesOnly = "yes";
      };
    }) fleet.machines
  );

  home.packages = [
    (pkgs.writeShellApplication {
      name = "kamino-fleet";
      runtimeInputs = [
        pkgs.jq
        pkgs.openssh
        pkgs.tailscale
      ];
      text = ''
        exec ${../../../named-hosts/kamino/fleet.sh} --inventory ${inventory} "$@"
      '';
    })
  ];
}
