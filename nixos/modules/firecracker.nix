{ pkgs, ... }:

# Activate with: sudo nixos-rebuild switch --flake path:/home/filken/home#arch-desktop
# Verify with: sudo bash /home/filken/home/nixos/scripts/check-firecracker.sh
# API socket: /run/slop-churner-vm/firecracker/slop-churner/root/firecracker.socket
# Never grant untrusted agents sudo access to jailer: its inputs are trusted.

let
  firecracker = pkgs.callPackage ../packages/firecracker-jailed.nix { };
  vmUser = "slop-churner-vm";
  runtimeDir = "/run/slop-churner-vm";
  launch = pkgs.writeShellScript "slop-churner-vm" ''
    set -euo pipefail

    # Systemd owns and limits this cgroup. Ask jailer to join that same group
    # rather than creating unmanaged cgroups outside the service's limits.
    cgroup=$(sed -n 's/^0::\///p' /proc/self/cgroup)
    test -n "$cgroup"
    test -c /dev/kvm

    exec ${firecracker}/bin/jailer \
      --id slop-churner \
      --exec-file ${firecracker}/bin/firecracker \
      --uid "$(id -u ${vmUser})" \
      --gid "$(id -g ${vmUser})" \
      --cgroup-version 2 \
      --parent-cgroup "$cgroup" \
      --chroot-base-dir ${runtimeDir} \
      --resource-limit no-file=1024 \
      --resource-limit fsize=8589934592 \
      -- --api-sock /firecracker.socket
  '';
in
{
  environment.systemPackages = [ firecracker ];

  # Keep the VM identity separate from the orchestrator and its credentials.
  # This initial service supports one VM; concurrent VMs need separate IDs.
  users.groups.${vmUser} = { };
  users.users.${vmUser} = {
    isSystemUser = true;
    group = vmUser;
    description = "Unprivileged jailed Firecracker process";
  };

  # Deliberately manual: this starts a jailed VMM waiting for configuration.
  # Guest images and slop_churner integration are a separate step.
  systemd.services.slop-churner-vm = {
    description = "Jailed Firecracker VMM for slop_churner";
    path = [ pkgs.coreutils pkgs.gnused ];
    serviceConfig = {
      Type = "exec";
      ExecStart = launch;
      User = "root"; # Jailer creates the jail, then drops to vmUser.
      Group = "root";
      RuntimeDirectory = "slop-churner-vm";
      RuntimeDirectoryMode = "0700";
      UMask = "0077";

      # Keep the process in the foreground so systemd owns its full lifetime.
      # Systemd supplies the PID/net namespaces before jailer pivots its root.
      PrivatePIDs = true;
      PrivateNetwork = true;
      PrivateTmp = true;
      ProtectSystem = "strict";
      ProtectHome = true;
      ProtectKernelTunables = true;
      ProtectKernelModules = true;
      ProtectKernelLogs = true;
      ProtectClock = true;
      ProtectHostname = true;
      # v1.18 auto-creates optional userfaultfd/Nitro devices found here.
      # This KVM-only service does not use them; keep the device allowlist exact.
      InaccessiblePaths = [ "/proc/misc" ];
      NoNewPrivileges = true;
      RestrictSUIDSGID = true;
      RestrictRealtime = true;
      LockPersonality = true;
      RestrictAddressFamilies = [ "AF_UNIX" ];
      CapabilityBoundingSet = [
        "CAP_CHOWN"
        "CAP_DAC_OVERRIDE"
        "CAP_FOWNER"
        "CAP_MKNOD"
        "CAP_SETGID"
        "CAP_SETUID"
        "CAP_SYS_ADMIN"
        "CAP_SYS_CHROOT"
      ];
      DevicePolicy = "closed";
      DeviceAllow = [ "/dev/kvm rwm" "/dev/net/tun rwm" ];

      CPUQuota = "200%";
      MemoryMax = "4G";
      MemorySwapMax = 0;
      TasksMax = 64;
      LimitCORE = 0;
      RuntimeMaxSec = "1h";
      TimeoutStopSec = "10s";
      KillMode = "control-group";
      Restart = "no";
    };
  };
}
