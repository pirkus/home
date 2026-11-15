{ lib, pkgs, ... }:
let
  loadQwen = pkgs.writeShellScript "load-qwen" ''
    set -eu
    if ${pkgs.curl}/bin/curl -fsS --max-time 10 http://127.0.0.1:1234/api/v1/models |
      ${pkgs.jq}/bin/jq -e 'any(.models[] | .loaded_instances[]; .id == "qwen/qwen3.8-27b" and .config.context_length == 131072 and .config.speculative_draft_mtp == true and .config.speculative_draft_max_tokens == 5)' >/dev/null; then
      exit 0
    fi
    exec ${pkgs.lmstudio-server}/bin/lms load qwen/qwen3.8-27b --context-length 131072 --parallel 1 --gpu max --speculative-draft-mtp --speculative-draft-max-tokens 5 --identifier qwen/qwen3.8-27b --yes
  '';
in {
  programs.pi-coding-agent = {
    enable = true;
    # The CLI is installed system-wide in modules/base.nix.
    package = null;
    mutableSettings = true;
    settings = {
      defaultProvider = "lmstudio";
      defaultModel = "qwen/qwen3.8-27b";
    };
    models.providers.lmstudio = {
      baseUrl = "http://127.0.0.1:1234/v1";
      api = "openai-completions";
      # Pi requires a key even though the local server needs no authentication.
      apiKey = "lmstudio";
      models = [ {
        id = "qwen/qwen3.8-27b";
        name = "Qwen3.8 27B (LM Studio)";
        reasoning = true;
        input = [ "text" "image" ];
        contextWindow = 131072;
        maxTokens = 65536;
        cost = { input = 0; output = 0; cacheRead = 0; cacheWrite = 0; };
      } ];
    };
  };

  # Merge Qwen defaults with existing LM Studio configuration.
  home.activation.configureLocalAi = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    ${pkgs.python3}/bin/python3 ${../scripts/configure-local-ai.py}
  '';

  systemd.user.services.qwen-model = {
    Unit = {
      Description = "Keep Qwen3.8-27B loaded with 128K context and MTP";
      Requires = [ "lmstudio.service" ];
      After = [ "lmstudio.service" ];
      PartOf = [ "lmstudio.service" ];
      StartLimitIntervalSec = 0;
    };
    Service = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = "${loadQwen}";
      TimeoutStartSec = 180;
      Restart = "on-failure";
      RestartSec = 30;
    };
    Install.WantedBy = [ "default.target" ];
  };

}
