{ ... }:
{
  imports = [
    ./disko.nix
    ./hardware-configuration.nix
    ./storage-configuration.nix
    ../../profiles/desktop.nix
    ../../modules/nvidia-desktop.nix
    ../../modules/inference-sleep-guard.nix
    ../../modules/firecracker.nix
  ];

  networking.hostName = "nixos-gpu-desktop";

  # Advertise nixos-gpu-desktop.local on the local network.
  services.avahi = {
    enable = true;
    nssmdns4 = true;
    openFirewall = true;
    settings = {
      server = {
        # Keep Docker addresses out of discovery and avoid IPv6 probe conflicts
        # when the Ethernet connection returns after suspend.
        allow-interfaces = [ "enp11s0" ];
        use-ipv6 = false;
      };
      publish = {
        disable-publishing = false;
        publish-addresses = true;
        publish-aaaa-on-ipv4 = false;
      };
    };
  };

  # Allow other computers to reach LM Studio.
  networking.firewall.allowedTCPPorts = [ 1234 ];

  # Start user services, including llmster, at boot without waiting for login.
  users.users.filken.linger = true;

  boot.loader.timeout = 10;

  system.nixos.tags = [ "AMD" ];

  # Opt in from the boot menu; the normal entry keeps the stock GPU behavior.
  specialisation.gpu-unlock.configuration.imports = [ ../../modules/gpu-unlock.nix ];

  # This should remain the NixOS release on which the machine was first installed.
  # Do not bump it just because nixpkgs is updated.
  system.stateVersion = "26.05";
}
