let
  publicKeys = import ../../../named-hosts/pubkeys.nix;
  # Fleet control-plane commands reach kamino hosts by tailnet address, not by
  # name, and OpenSSH looks the key up under whatever it connected to, so each
  # key is pinned under both.
  kaminoAddresses = {
    kamino1 = "100.72.148.9";
    kamino2 = "100.67.227.82";
    kamino3 = "100.67.178.121";
    kamino4 = "100.120.209.125";
    kamino5 = "100.127.59.11";
    kamino6 = "100.65.213.115";
    kamino7 = "100.124.45.106";
    kamino8 = "100.115.11.42";
    kamino9 = "100.113.16.10";
    kamino10 = "100.126.253.87";
    kamino11 = "100.66.219.33";
    kamino12 = "100.125.33.37";
    kamino13 = "100.108.184.8";
    kamino14 = "100.99.162.65";
    kamino15 = "100.113.151.100";
  };
  # pubkeys.nix also sets gpg.age recipients; these CI boxes get no secrets,
  # so their host keys live only here. kamino12 serves no ed25519 host key.
  hostKeys = publicKeys // {
    kamino11 = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILl16XFKkHWd9o/VoijQRQC694dP8UNvHh89n6A/bHoL";
    kamino12 = "ecdsa-sha2-nistp256 AAAAE2VjZHNhLXNoYTItbmlzdHAyNTYAAAAIbmlzdHAyNTYAAABBBEshOkMmn5Xc8X1VC5eSRqS3FAkF39XzJhTkoQnroFzOdhP2ZHnBGe8bIRKlKcvGkq9+5HNuFtVoDmPlo4jcx7Y=";
    kamino13 = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIF49r4Tr2PHHZKJ+BwULBxllvylCN49qPMjlYZxmRCuZ";
    kamino14 = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIL4JxoJp0b/xz26V1pQAKDYXFNEdvfHqQR7jrDy9hcUV";
    kamino15 = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILKbOBDwDn3k7SrjcMt8Hh5luusDRt99xjXeAE2denfF";
  };
  kaminoKnownHosts = builtins.concatStringsSep "\n" (
    builtins.concatMap (
      number:
      let
        name = "kamino${toString number}";
      in
      [
        "${name}.tail950b36.ts.net ${hostKeys.${name}}"
        "${kaminoAddresses.${name}} ${hostKeys.${name}}"
      ]
    ) (builtins.genList (index: index + 1) 15)
  );
in
builtins.readFile ./known_hosts + "\n" + kaminoKnownHosts + "\n"
