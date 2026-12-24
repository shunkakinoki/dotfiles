{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:
let
  inherit (inputs) host;
  homeDir = config.home.homeDirectory;
  setupScript = pkgs.replaceVars ./activate.sh {
    awk = "${pkgs.gawk}/bin/awk";
    blkid = "${pkgs.util-linux}/bin/blkid";
    diff = "${pkgs.diffutils}/bin/diff";
    find = "${pkgs.findutils}/bin/find";
    findmnt = "${pkgs.util-linux}/bin/findmnt";
    smartctl = "${pkgs.smartmontools}/bin/smartctl";
    systemctl = "${pkgs.systemd}/bin/systemctl";
    tune2fs = "${pkgs.e2fsprogs}/bin/tune2fs";
  };
  serviceFile = "${homeDir}/.config/k3s/k3s.service";
  mountFile = "${homeDir}/.config/k3s/var-lib-rancher-k3s-agent-containerd.mount";
  journaldFile = "${homeDir}/.config/k3s/journald.conf.d/10-kyber-limits.conf";
  healthServiceFile = "${homeDir}/.config/k3s/kyber-host-health.service";
  healthTimerFile = "${homeDir}/.config/k3s/kyber-host-health.timer";
  smartdServiceFile = "${homeDir}/.config/k3s/kyber-smartd.service";
  tmpMountFile = "${homeDir}/.config/k3s/tmp.mount";
  openclawCacheMountFile = "${homeDir}/.config/k3s/home-ubuntu-.cache-openclaw.mount";
  atuinMountFile = "${homeDir}/.config/k3s/home-ubuntu-.local-share-atuin.mount";
  runtimeIoFile = "${homeDir}/.config/k3s/k3s-io.conf";
  podsIoFile = "${homeDir}/.config/k3s/kubepods-io.conf";
in
lib.mkIf (pkgs.stdenv.hostPlatform.isLinux && (host.isK3sServer || host.isKyber)) {
  # The script reads its unit sources through the links that linkGeneration writes.
  home.activation.setupK3s = config.lib.dag.entryAfter [ "linkGeneration" ] ''
    ${pkgs.bash}/bin/bash "${setupScript}" \
      "${serviceFile}" \
      "${homeDir}/.kube" \
      "${mountFile}" \
      "${journaldFile}" \
      "${healthServiceFile}" \
      "${healthTimerFile}" \
      "${smartdServiceFile}" \
      "${tmpMountFile}" \
      "${runtimeIoFile}" \
      "${podsIoFile}" \
      "${openclawCacheMountFile}" \
      "${atuinMountFile}"
  '';
}
