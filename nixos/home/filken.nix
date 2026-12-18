{ lib, pkgs, ... }:
let
  # Keep all Home Manager-managed dotfiles in one canonical directory.
  dotfile = rel: ./dotfiles + "/${rel}";

  fallbackWallpaper = pkgs.writeText "i3-fallback-wallpaper.ppm" ''
    P3
    1 1
    255
    8 5 43
  '';

  originalI3 = builtins.readFile (dotfile ".config/i3/config");

  originalNano = builtins.readFile (dotfile ".config/nano/nanorc");

  patchedNano = builtins.replaceStrings
    [
      "/usr/share/nano/*.nanorc"
      "/usr/share/nano-syntax-highlighting/*.nanorc"
    ]
    [
      "${pkgs.nano}/share/nano/*.nanorc"
      "${pkgs.nano-syntax-highlighting}/share/nano/*.nanorc"
    ]
    originalNano;

  patchedI3 = builtins.replaceStrings
    [
      "/usr/bin/firefox"
      "/usr/bin/thunar"
      "/usr/lib/polkit-gnome/polkit-gnome-authentication-agent-1"
      "/usr/share/endeavouros/backgrounds/endeavouros-wallpaper.png"
      "exec xrandr --output DP-4 --mode 3440x1440 -r 144.00"
      "exec --no-startup-id udiskie --no-automount --tray"
    ]
    [
      "firefox"
      "thunar"
      "${pkgs.polkit_gnome}/libexec/polkit-gnome-authentication-agent-1"
      "${fallbackWallpaper}"
      "# display mode is handled by ~/.screenlayout/monitor.sh + autorandr"
      "# udiskie is managed once by Home Manager for both i3 and Hyprland"
    ]
    originalI3;

  patchedI3Scripts = pkgs.runCommand "filken-i3-scripts" {
    nativeBuildInputs = [ pkgs.bash pkgs.perl pkgs.python3 ];
  } ''
    mkdir -p "$out"
    cp -R ${dotfile ".config/i3/scripts"}/. "$out"/
    chmod -R u+w "$out"
    if grep -q '/usr/bin/powerprofilesctl' "$out/ppd-status"; then
      substituteInPlace "$out/ppd-status" \
        --replace-fail "/usr/bin/powerprofilesctl" "powerprofilesctl"
    fi
    substituteInPlace "$out/lmstudio_status" \
      --replace-fail 'LMS_COMMAND = "lms"' 'LMS_COMMAND = "${pkgs.lmstudio-server}/bin/lms"'
    patchShebangs "$out"
  '';

  hyprClipboard = pkgs.writeShellScriptBin "hypr-clipboard" ''
    set -eu
    selection="$(${pkgs.cliphist}/bin/cliphist list | ${pkgs.rofi}/bin/rofi -dmenu -i -p Clipboard -config "$HOME/.config/rofi/rofidmenu.rasi" || true)"
    [ -n "$selection" ] || exit 0
    printf '%s\n' "$selection" | ${pkgs.cliphist}/bin/cliphist decode | ${pkgs.wl-clipboard}/bin/wl-copy
  '';

  steamPlain = pkgs.writeShellScriptBin "steam-plain" ''
    exec ${pkgs.steam}/bin/steam "$@"
  '';

in
{
  imports = [ ./local-ai.nix ./ai-gaming.nix ./strata.nix ];

  home = {
    username = "filken";
    homeDirectory = "/home/filken";
    stateVersion = "26.05";
    sessionPath = [ "/home/filken/.local/bin" ];

    packages = with pkgs; [
      # Authenticate with `tgl auth login --handle filip.lovich.us`.
      # App passwords stay in the user credential store, outside Nix.
      (callPackage ../packages/tangled-cli.nix { })
      nodejs
      firefox
      signal-desktop
      emacs
      mc
      tmux
      pinta
      (callPackage ../packages/unsloth-desktop.nix { })

      # i3 and Hyprland only need GTK; skip Arc's broken GNOME Shell assets.
      (arc-theme.overrideAttrs (old: {
        mesonFlags = builtins.filter
          (flag: !(lib.hasPrefix "-Dthemes=" flag))
          (old.mesonFlags or [ ])
          ++ [ (lib.mesonOption "themes" "gtk3,gtk4") ];
      }))
      qogir-theme
      qogir-icon-theme

      rustup
      # Lean toolchain manager, including the lean and lake commands.
      elan

      # Sandbox for `slop-churner --isolation bubblewrap`: mounts the host read-only
      # with only the task worktree writable. Needs no root, no KVM and no guest
      # images — see the "Isolation" section of the slop_churner README.
      bubblewrap

      bash
      coreutils
      gnugrep
      gnused
      gawk
      findutils
      procps
      iproute2
      networkmanager
      zenity
      haskellPackages.greenclip

      openssl

      # Wayland / Hyprland user-side helpers.
      hyprClipboard
      steamPlain
    ];
  };

  programs.home-manager.enable = true;

  programs.lmstudio = {
    home = "/home/filken/.lmstudio";
    server = {
      enable = true;
      autostart = true;
      port = 1234;
    };
  };

  # default.target pulls this service in; ordering after it creates a cycle.
  systemd.user.services.lmstudio.Unit.After = lib.mkForce [ ];
  # Also bind the HTTP API to LAN interfaces; the firewall permits TCP 1234.
  systemd.user.services.lmstudio.Service.Environment = [ "LMS_SERVER_HOST=0.0.0.0" ];

  services.udiskie = {
    enable = true;
    automount = true;
    notify = true;
    tray = "auto";
  };

  # Let pcscd own the card; scdaemon's built-in CCID driver would fight it.
  programs.gpg = {
    enable = true;
    scdaemonSettings.disable-ccid = true;
  };

  # SSH keys are FIDO2 ed25519-sk handles; the private part stays on the
  # YubiKey. Create them with ssh-keygen (see the setup notes).
  programs.ssh = {
    enable = true;
    enableDefaultConfig = false;
    settings = {
      "github.com" = {
        IdentityFile = "~/.ssh/id_ed25519_sk_github";
        IdentitiesOnly = true;
      };
      "tangled.org" = {
        IdentityFile = "~/.ssh/id_ed25519_sk_tangled";
        IdentitiesOnly = true;
      };
    };
  };

  # GitHub CLI. Authenticate once with `gh auth login`; use SSH for git so
  # pushes go through the YubiKey-backed key.
  programs.gh = {
    enable = true;
    settings.git_protocol = "ssh";
  };

  programs.zsh = {
    enable = true;
    enableCompletion = true;
    autosuggestion.enable = true;
    history = {
      path = "$HOME/.histfile";
      size = 1000;
      save = 1000;
    };
    initContent = ''
      bindkey -e
    '';
  };

  programs.starship = {
    enable = true;
    settings = builtins.fromTOML (builtins.readFile (dotfile ".config/starship.toml"));
  };

  # A user desktop entry shadows Steam's stock entry and launches it unwrapped.
  xdg.desktopEntries.steam = {
    name = "Steam";
    genericName = "Video game digital distribution platform";
    exec = "${steamPlain}/bin/steam-plain %U";
    icon = "steam";
    terminal = false;
    categories = [ "Network" "FileTransfer" "Game" ];
    mimeType = [ "x-scheme-handler/steam" ];
  };

  home.file.".emacs.d/init.el".source = dotfile ".emacs.d/init.el";
  home.file.".Xresources".source = dotfile ".Xresources";
  home.file.".Xmodmap".source = dotfile ".Xmodmap";

  # Run the idle suspend timer under a dedicated name.
  home.file.".local/bin/xautosuspend".source = "${pkgs.xautolock}/bin/xautolock";

  xdg.configFile."i3/config".text = patchedI3;
  xdg.configFile."i3/i3blocks.conf".source = dotfile ".config/i3/i3blocks.conf";
  xdg.configFile."i3/scripts" = {
    source = patchedI3Scripts;
    recursive = true;
  };

  xdg.configFile."rofi" = {
    source = dotfile ".config/rofi";
    recursive = true;
  };

  xdg.configFile."gtk-3.0" = {
    source = dotfile ".config/gtk-3.0";
    recursive = true;
  };

  xdg.configFile."xfce4/terminal" = {
    source = dotfile ".config/xfce4/terminal";
    recursive = true;
  };

  xdg.configFile."nano/nanorc".text = patchedNano;

  # The old i3 config calls ~/.screenlayout/monitor.sh. Keep its X11 path
  # connector-agnostic and seed autorandr by EDID on the first i3 login.
  home.file.".screenlayout/monitor.sh" = {
    executable = true;
    text = ''
      #!${pkgs.bash}/bin/bash
      set -u

      target_mode="3440x1440"
      target_rate="144"
      xrandr_bin="${pkgs.xrandr}/bin/xrandr"
      autorandr_bin="${pkgs.autorandr}/bin/autorandr"

      detected="$($autorandr_bin --detected --match-edid 2>/dev/null || true)"
      if [[ -n "$detected" ]] && $autorandr_bin --change --match-edid; then
        exit 0
      fi

      output="$($xrandr_bin --query | ${pkgs.gawk}/bin/awk -v mode="$target_mode" '
        /^[^[:space:]]+ connected/    { out=$1; connected=1; next }
        /^[^[:space:]]+ disconnected/ { connected=0; next }
        connected && $1 == mode       { print out; exit }
      ')"

      if [[ -z "$output" ]]; then
        output="$($xrandr_bin --query | ${pkgs.gawk}/bin/awk '/^[^[:space:]]+ connected/ { print $1; exit }')"
      fi

      [[ -n "$output" ]] || exit 0

      if ! $xrandr_bin --output "$output" --mode "$target_mode" --rate "$target_rate" --primary; then
        if ! $xrandr_bin --output "$output" --mode "$target_mode" --primary; then
          $xrandr_bin --output "$output" --auto --primary || true
        fi
      fi

      fingerprint="$($autorandr_bin --fingerprint 2>/dev/null || true)"
      if [[ -n "$fingerprint" ]]; then
        profile_hash="$(printf '%s' "$fingerprint" | ${pkgs.coreutils}/bin/sha256sum | ${pkgs.coreutils}/bin/cut -c1-12)"
        profile="arch-desktop-$profile_hash"
        if [[ ! -d "$HOME/.config/autorandr/$profile" ]]; then
          $autorandr_bin --save "$profile" >/dev/null 2>&1 || true
        fi
      fi
    '';
  };

  # Keep the Hyprland config as a normal repo file, parallel to the existing
  # .config/i3/config. NixOS owns the compositor/session package; Home Manager
  # just links the user-editable Lua config into ~/.config/hypr.
  xdg.configFile."hypr/hyprland.lua".source = dotfile ".config/hypr/hyprland.lua";

  # Waybar deliberately mirrors the old i3bar: bottom position, numeric
  # workspaces, dark palette, and the same basic CPU/memory/network/audio/clock
  # information. It only runs from the Hyprland start hook.
  xdg.configFile."waybar/config.jsonc".text = builtins.toJSON {
    layer = "top";
    position = "bottom";
    height = 28;
    spacing = 4;
    modules-left = [ "hyprland/workspaces" "hyprland/window" ];
    modules-right = [ "pulseaudio" "cpu" "memory" "network" "tray" "clock" ];

    "hyprland/workspaces" = {
      format = "{name}";
      # `hyprctl dispatch` takes a native dispatcher and cannot evaluate Lua.
      on-scroll-up = "hyprctl dispatch workspace e+1";
      on-scroll-down = "hyprctl dispatch workspace e-1";
    };
    "hyprland/window" = {
      max-length = 80;
      separate-outputs = true;
    };
    pulseaudio = {
      format = "  {volume}%";
      format-muted = "󰝟 muted";
      on-click = "pavucontrol";
    };
    cpu.format = "  {usage}%";
    memory.format = "  {}%";
    network = {
      format-wifi = "  {essid}";
      format-ethernet = "󰈀  {ipaddr}";
      format-disconnected = "󰖪";
      tooltip-format = "{ifname}: {ipaddr}/{cidr}";
    };
    tray.spacing = 8;
    clock = {
      format = "{:%a %Y-%m-%d  %H:%M}";
      tooltip-format = "<tt>{calendar}</tt>";
    };
  };

  xdg.configFile."waybar/style.css".text = ''
    * {
      font-family: "Noto Sans", "Symbols Nerd Font";
      font-size: 14px;
      min-height: 0;
    }

    window#waybar {
      background: #383c4a;
      color: #ffffff;
      border: none;
    }

    #workspaces button {
      padding: 0 8px;
      color: #b0b5bd;
      background: #08052b;
      border: 0;
      border-radius: 0;
    }

    #workspaces button.active {
      color: #ffffff;
      background: #5294e2;
    }

    #workspaces button.urgent {
      color: #ffffff;
      background: #e53935;
    }

    #window,
    #pulseaudio,
    #cpu,
    #memory,
    #network,
    #tray,
    #clock {
      padding: 0 9px;
      color: #ffffff;
    }

    #clock {
      color: #e345ff;
    }
  '';

  xdg.configFile."mako/config".text = ''
    font=Noto Sans 12
    background-color=#383c4aff
    text-color=#ffffffff
    border-color=#5294e2ff
    border-size=2
    border-radius=0
    default-timeout=5000
  '';

  xdg.configFile."hypr/hyprlock.conf".text = ''
    general {
      disable_loading_bar = true
      hide_cursor = true
    }

    background {
      monitor =
      color = rgb(08052b)
    }

    input-field {
      monitor =
      size = 360, 52
      outline_thickness = 2
      outer_color = rgb(5294e2)
      inner_color = rgb(383c4a)
      font_color = rgb(ffffff)
      fade_on_empty = false
      placeholder_text = <i>Password...</i>
      position = 0, -40
      halign = center
      valign = center
    }
  '';
}
