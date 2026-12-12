{ pkgs, ... }:
{
  # Smartcard stack for the OpenPGP, PIV and age applets on the YubiKey.
  services.pcscd.enable = true;
  hardware.gpgSmartcards.enable = true;
  services.udev.packages = [
    pkgs.yubikey-personalization
    pkgs.libfido2
    (pkgs.writeTextDir "lib/udev/rules.d/71-yubikey-keyboard.rules" ''
      # 69-yubikey.rules also tags the OTP keyboard as a security token.
      # logind then synthesizes input change events on every VT switch; Xorg
      # removes/re-adds this device during the handoff and can stay paused.
      # https://github.com/systemd/systemd/issues/43352
      # Treat evdev as a normal keyboard. USB and hidraw keep token access.
      SUBSYSTEM=="input", KERNEL=="event*", ATTRS{idVendor}=="1050", ENV{ID_SECURITY_TOKEN}="", TAG-="uaccess"
    '')
  ];

  environment.systemPackages = with pkgs; [
    yubikey-manager # ykman
    yubioath-flutter # TOTP/OATH GUI
    age-plugin-yubikey
    pam_u2f
    libfido2
  ];

  # gpg-agent handles the OpenPGP card (commit signing, encryption). SSH uses
  # FIDO2 ed25519-sk keys, which need no agent, so SSH support stays off here
  # to avoid clashing with any ssh-agent.
  programs.gnupg.agent = {
    enable = true;
    enableSSHSupport = false;
    pinentryPackage = pkgs.pinentry-gnome3;
  };

  # Share the pam-u2f settings without enabling U2F for every PAM service.
  security.pam.u2f.settings = {
    authfile = "/etc/u2f_mappings";
    cue = true;
  };

  # Password authentication remains available because U2F is sufficient rather
  # than required. Add another service explicitly if it should accept the key.
  security.pam.services.sudo.u2f = {
    enable = true;
    control = "sufficient";
  };
  security.pam.services.greetd.u2f = {
    enable = true;
    control = "sufficient";
  };
  security.pam.services.hyprlock.u2f = {
    enable = true;
    control = "sufficient";
  };

  # /etc/u2f_mappings contains hardware-specific credential material and is not
  # in the public repo. Generate it after install with:
  #   nix shell nixpkgs#pam_u2f -c sh -c 'pamu2fcfg | sudo tee /etc/u2f_mappings'
  # and append each additional key with `pamu2fcfg -n | sudo tee -a`.
}
