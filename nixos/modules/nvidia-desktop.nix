{ config, lib, pkgs, ... }:
{
  services.xserver.videoDrivers = [ "nvidia" ];

  # CDI exposes the host GPUs and matching driver libraries to Strata's container.
  hardware.nvidia-container-toolkit.enable = true;

  hardware.graphics = {
    enable = true;
    # Required by Steam and other 32-bit games/applications.
    enable32Bit = true;
  };

  # NVIDIA can request a VT switch during suspend preparation. Xorg must still
  # be running to acknowledge it; freezing user.slice first can deadlock.
  systemd.services.systemd-suspend.environment = {
    SYSTEMD_SLEEP_FREEZE_USER_SESSIONS = "false";
  };

  # The upstream autorandr unit is wanted by sleep.target, so it runs on the
  # way into sleep, and DRM hotplug events can start it during GPU restore.
  # Neither may query Xorg until NVIDIA has restored VRAM and the original VT.
  systemd.services.autorandr = lib.mkIf config.services.autorandr.enable {
    wantedBy = lib.mkForce [ ];
    after = [
      "systemd-suspend.service"
      "systemd-hibernate.service"
      "nvidia-resume.service"
    ];
    serviceConfig.TimeoutStartSec = 30;
  };

  # Run on every wake even if there was no DRM hotplug event. --force also
  # reapplies an unchanged profile: the saved RandR state can look correct
  # while the physical monitor is still blank after resume.
  systemd.services.autorandr-resume = lib.mkIf config.services.autorandr.enable {
    description = "Restore monitor configuration after NVIDIA resume";
    wantedBy = [ "systemd-suspend.service" "systemd-hibernate.service" ];
    after = [
      "systemd-suspend.service"
      "systemd-hibernate.service"
      "nvidia-resume.service"
      "autorandr.service"
    ];
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${pkgs.autorandr}/bin/autorandr --batch --change --force --match-edid";
      TimeoutStartSec = 30;
    };
  };

  services.autorandr.hooks.postswitch = lib.mkIf config.services.autorandr.enable {
    "wake-display" = "${pkgs.xset}/bin/xset dpms force on";
  };

  hardware.nvidia = {
    modesetting.enable = true;

    open = true;

    nvidiaSettings = true;

    # Matches the old Arch setup that enabled nvidia-persistenced.
    nvidiaPersistenced = true;

    # Preserve graphics and CUDA allocations using NVIDIA's systemd sleep units
    # to try to avoid the black screen seen with kernel suspend notifications.
    powerManagement = {
      enable = true;
      kernelSuspendNotifier = false;
    };

    # Explicitly disable notifications even when the driver defaults to them.
    moduleParams.nvidia.NVreg_UseKernelSuspendNotifiers = 0;

    # Both GPUs can hold about 28 GiB in total; use the disk for saved VRAM.
    moduleParams.nvidia.NVreg_TemporaryFilePath = "/var/tmp";

    # Deliberately do not enable laptop-only Dynamic Boost or PRIME offload.
  };
}
