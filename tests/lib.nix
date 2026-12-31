{
  pkgs,
  lib,
  inputs,
}:
let
  nixpkgsConfig = import ../lib/nixpkgs-config.nix {
    nixpkgsLib = inputs.nixpkgs.lib;
  };
  mockPkg = name: {
    pname = name;
    inherit name;
  };
in
{
  lib-kamino-shortcuts =
    let
      kamino = import ../home-manager/programs/kamino { inherit lib pkgs; };
      fish = kamino.programs.fish;
      fleet = import ../named-hosts/kamino/fleet.nix { };
      functions = pkgs.writeText "kamino-shortcuts.fish" (
        lib.concatStringsSep "\n" (
          lib.mapAttrsToList (name: value: ''
            function ${name}
              ${value.body}
            end
          '') fish.functions
        )
        + "\nsource ${./kamino-shortcuts.fish} $argv\n"
      );
    in
    assert builtins.length (builtins.attrNames fish.shellAbbrs) == 5 * builtins.length fleet.machines;
    assert lib.all (name: builtins.hasAttr name fish.functions) (builtins.attrValues fish.shellAbbrs);
    pkgs.runCommand "lib-kamino-shortcuts" { nativeBuildInputs = [ pkgs.fish ]; } ''
      fish --no-config ${functions} ${lib.escapeShellArgs (map (machine: machine.name) fleet.machines)}
      touch "$out"
    '';

  lib-kamino-fleet =
    let
      fleet = import ../named-hosts/kamino/fleet.nix { count = 100; };
      first = builtins.elemAt fleet.machines 0;
      last = builtins.elemAt fleet.machines 100;
      names = map (machine: machine.name) fleet.machines;
    in
    assert builtins.length fleet.machines == 101;
    assert first.name == "kamino";
    assert last.name == "kamino100";
    assert last.hostname == "kamino100.tail950b36.ts.net";
    assert last.user == "root";
    assert builtins.length (lib.unique names) == 101;
    pkgs.runCommand "lib-kamino-fleet" { } ''
      touch $out
    '';

  remove-stale-gh-credential-helpers =
    pkgs.runCommand "remove-stale-gh-credential-helpers" { nativeBuildInputs = [ pkgs.git ]; }
      ''
        cfg=$PWD/gitconfig
        git config --file "$cfg" user.name tester
        git config --file "$cfg" --add credential.https://github.com.helper ""
        git config --file "$cfg" --add credential.https://github.com.helper \
          "!/nix/store/0000-gh-2.101.0/bin/.gh-wrapped auth git-credential"
        git config --file "$cfg" --add credential.https://gist.github.com.helper ""
        git config --file "$cfg" --add credential.https://gist.github.com.helper \
          "!/nix/store/0000-gh-2.101.0/bin/.gh-wrapped auth git-credential"
        git config --file "$cfg" credential.https://example.com.helper store

        for _ in 1 2; do
          bash ${../home-manager/activation/remove-stale-gh-credential-helpers.sh} "$(command -v git)" "$cfg"
        done

        test "$(git config --file "$cfg" user.name)" = tester
        test "$(git config --file "$cfg" credential.https://example.com.helper)" = store
        if grep -q 'github.com' "$cfg"; then
          echo "FAIL: stale gh credential sections remain" && exit 1
        fi

        printf '[credential "https://github.com"]\n\thelper = !gh auth git-credential\n' > kept
        bash ${../home-manager/activation/remove-stale-gh-credential-helpers.sh} "$(command -v git)" "$PWD/kept"
        test "$(git config --file kept credential.https://github.com.helper)" = "!gh auth git-credential"

        printf '[user]\n\tname = tester\n[credential]\n\thelper =\n' > reset
        for _ in 1 2; do
          bash ${../home-manager/activation/remove-stale-gh-credential-helpers.sh} "$(command -v git)" "$PWD/reset"
        done
        test "$(git config --file reset user.name)" = tester
        if git config --file reset --get-all credential.helper >/dev/null; then
          echo "FAIL: empty generic credential reset remains" && exit 1
        fi

        printf '[credential]\n\thelper = osxkeychain\n' > generic
        bash ${../home-manager/activation/remove-stale-gh-credential-helpers.sh} "$(command -v git)" "$PWD/generic"
        test "$(git config --file generic credential.helper)" = osxkeychain

        printf '[credential]\n\thelper =\n\tuseHttpPath = true\n' > mixed
        bash ${../home-manager/activation/remove-stale-gh-credential-helpers.sh} "$(command -v git)" "$PWD/mixed"
        test "$(git config --file mixed credential.usehttppath)" = true
        test "$(git config --file mixed --get-all credential.helper | wc -l)" -eq 1

        bash ${../home-manager/activation/remove-stale-gh-credential-helpers.sh} "$(command -v git)" "$PWD/missing"
        test ! -e missing
        touch "$out"
      '';

  lib-nixpkgs-config = pkgs.runCommand "lib-nixpkgs-config" { } ''
    ${
      if nixpkgsConfig ? allowUnfree && nixpkgsConfig.allowUnfree then
        ''echo "lib/nixpkgs-config.nix: allowUnfree is true"''
      else
        ''echo "FAIL: allowUnfree must be true" && exit 1''
    }
    touch $out
  '';

  lib-nixpkgs-unfree-predicate = pkgs.runCommand "lib-nixpkgs-unfree-predicate" { } ''
    ${lib.concatMapStringsSep "\n"
      (
        name:
        let
          allowed = nixpkgsConfig.allowUnfreePredicate (mockPkg name);
        in
        if allowed then
          ''echo "${name} is allowed by unfree predicate"''
        else
          ''echo "FAIL: ${name} should be allowed by unfree predicate" && exit 1''
      )
      [
        "1password"
        "claude-code"
        "clickup"
        "crush"
        "qwen-code"
        "slack"
      ]
    }
    touch $out
  '';
}
