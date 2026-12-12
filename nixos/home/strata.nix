{ lib, pkgs, ... }:
let
  # Updated deliberately, rather than pulling a different engine on each start.
  image = "ghcr.io/niko1221/strata@sha256:f39099f531b2ee7be4f441a8db774a31dad02d5ab84b71de331f82128d402951";
  # The pinned image's entrypoint generates a key by default. Keep its model
  # preparation, monitoring and shutdown behavior, but explicitly opt out of
  # authentication. Docker publishes this server on host loopback only.
  noAuthLaunch = pkgs.writeText "strata-no-auth.sh" ''
    set -eu
    launcher=/opt/strata/entrypoint.sh
    test "$(grep -Fc 'set -- launch --no-tui --access lan' "$launcher")" -eq 1
    unset API_KEY API_KEY_FILE
    sed \
      -e 's/^set -- launch --no-tui /set -- launch --no-tui --no-api-key /' \
      -e 's/^if \[ -z "$key" \]; then$/if false; then/' \
      "$launcher" > /tmp/strata-no-auth.sh
    exec /bin/sh /tmp/strata-no-auth.sh
  '';
  ensureImage = pkgs.writeShellScript "strata-ensure-image" ''
    ${pkgs.docker}/bin/docker image inspect ${image} >/dev/null 2>&1 ||
      exec ${pkgs.docker}/bin/docker pull ${image}
  '';
  container = pkgs.writeShellApplication {
    name = "strata-container";
    runtimeInputs = [ pkgs.python3 pkgs.docker ];
    text = ''exec python3 ${../scripts/strata-container.py} "$@"'';
  };
  switchSource = pkgs.runCommand "local-ai-switch.py" {
    nativeBuildInputs = [ pkgs.python3 ];
  } ''
    export PYTHONDONTWRITEBYTECODE=1
    export LOCAL_AI_SWITCH_SOURCE=${../scripts/local-ai-switch.py}
    python3 ${../scripts/tests/test_local_ai_switch.py}
    cp ${../scripts/local-ai-switch.py} "$out"
  '';
  switch = pkgs.writeShellApplication {
    name = "local-ai-switch";
    runtimeInputs = [ pkgs.python3 pkgs.systemd ];
    text = ''exec python3 ${switchSource} "$@"'';
  };
  startStrata = pkgs.writeShellApplication {
    name = "strata-start";
    runtimeInputs = [ switch pkgs.systemd ];
    text = ''
      if ! local-ai-switch strata; then
        read -r -p "Press Enter to close." _ || true
        exit 1
      fi
      echo "Strata is starting at http://127.0.0.1:8080. First start downloads the model."
      echo "Close this window to leave Strata running. Stop it with strata-stop."
      exec journalctl --user --unit=strata.service --follow --lines=30
    '';
  };
  startLmstudio = pkgs.writeShellApplication {
    name = "lmstudio-start";
    runtimeInputs = [ switch ];
    text = ''
      if ! local-ai-switch lmstudio; then
        read -r -p "Press Enter to close." _ || true
        exit 1
      fi
    '';
  };
  stopStrata = pkgs.writeShellApplication {
    name = "strata-stop";
    runtimeInputs = [ pkgs.systemd ];
    text = ''exec systemctl --user stop strata.service'';
  };
in {
  home.packages = [ switch startStrata startLmstudio stopStrata ];

  # No Install/WantedBy: Strata starts only when explicitly requested.
  systemd.user.services.strata = {
    Unit = {
      Description = "Strata — Qwen3.8-Flash-Next IQ3_XXS (local API)";
      Conflicts = [ "lmstudio.service" ];
      Before = [ "lmstudio.service" ];
      ConditionPathExists = "!%t/lmstudio-gaming/active";
    };
    Service = {
      Type = "notify";
      RuntimeDirectory = "strata";
      RuntimeDirectoryMode = "0700";
      ExecStartPre = [
        "${ensureImage}"
        "${pkgs.coreutils}/bin/touch %t/strata/active"
      ];
      ExecStart = lib.escapeShellArgs [
        "${container}/bin/strata-container" "--rm" "--name" "strata"
        "--device" "nvidia.com/gpu=all"
        "--publish" "127.0.0.1:8080:8080"
        "--ulimit" "memlock=-1:-1" "--shm-size" "2g"
        "--stop-timeout" "120"
        "--volume" "strata-data:/data"
        "--volume" "${noAuthLaunch}:/opt/strata/local-entrypoint.sh:ro"
        "--env" "FAMILY=qwen" "--env" "MODEL=IQ3_XXS"
        "--env" "CONTEXT=256k" "--env" "PARALLEL=1"
        "--env" "VISION=off" "--env" "TUNE=skip"
        "--env" "GPU_ROLES=0=main,1=helper"
        "--env" "STRATA_SET=idle-unload=600"
        image "/bin/sh" "/opt/strata/local-entrypoint.sh"
      ];
      # Let the supervisor finish an in-flight Docker start before stopping it.
      KillMode = "process";
      TimeoutStartSec = "infinity";
      TimeoutStopSec = 150;
      Restart = "no";
    };
  };

  # Conflicts makes systemctl starts mutually exclusive; the marker also
  # prevents the lms CLI from silently starting llmster while Strata owns GPUs.
  systemd.user.services.lmstudio.Unit = {
    Conflicts = [ "strata.service" ];
    ConditionPathExists = lib.mkAfter [ "!%t/strata/active" ];
  };

  xdg.desktopEntries.strata-start = {
    name = "Start Strata (Qwen3.8-Flash-Next)";
    comment = "Stop LM Studio and start Strata; show download and startup logs";
    exec = "${startStrata}/bin/strata-start";
    icon = "utilities-terminal";
    terminal = true;
    categories = [ "Development" ];
  };
  xdg.desktopEntries.lmstudio-start = {
    name = "Switch to LM Studio";
    comment = "Stop Strata and start the LM Studio API";
    exec = "${startLmstudio}/bin/lmstudio-start";
    icon = "utilities-terminal";
    terminal = true;
    categories = [ "Development" ];
  };
  xdg.desktopEntries.strata-stop = {
    name = "Stop Strata";
    exec = "${stopStrata}/bin/strata-stop";
    icon = "process-stop";
    terminal = false;
    categories = [ "Development" ];
  };
}
