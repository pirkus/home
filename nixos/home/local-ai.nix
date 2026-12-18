{ lib, pkgs, ... }:
let
  strataModel = {
    reasoning = true;
    input = [ "text" ];
    contextWindow = 262144;
    maxTokens = 32768;
    compat = {
      supportsStore = false;
      supportsDeveloperRole = false;
      supportsReasoningEffort = true;
      maxTokensField = "max_tokens";
      reasoningEffortMap.off = "none";
    };
    cost = { input = 0; output = 0; cacheRead = 0; cacheWrite = 0; };
  };
in
{
  programs.pi-coding-agent = {
    enable = true;
    # The CLI is installed system-wide in modules/base.nix.
    package = null;
    mutableSettings = true;
    settings = {
      packages = [ "npm:pi-web-access" ];
      defaultProvider = "lmstudio";
      defaultModel = "qwen/qwen4-35b-a3b";
      defaultThinkingLevel = "low";
    };
    models.providers.lmstudio = {
      baseUrl = "http://127.0.0.1:1234/v1";
      api = "openai-completions";
      # Pi requires a key even though the local server needs no authentication.
      apiKey = "lmstudio";
      models = [ {
        id = "qwen/qwen4-35b-a3b";
        name = "Qwen4 35B A3B (LM Studio)";
        reasoning = true;
        thinkingLevelMap = {
          # The current LM Studio template rejects off; Qwen4 has no medium effort.
          off = null;
          minimal = null;
          low = "low";
          medium = null;
          high = "high";
          xhigh = "xhigh";
          max = null;
        };
        input = [ "text" "image" ];
        contextWindow = 262144;
        maxTokens = 65536;
        samplingParams = { temperature = 1.0; top_p = 0.95; top_k = 20; };
        compat.supportsReasoningEffort = true;
        cost = { input = 0; output = 0; cacheRead = 0; cacheWrite = 0; };
      } {
        id = "qwen/qwen3.8-27b";
        name = "Qwen3.8 27B (LM Studio)";
        reasoning = true;
        input = [ "text" "image" ];
        contextWindow = 131072;
        maxTokens = 65536;
        cost = { input = 0; output = 0; cacheRead = 0; cacheWrite = 0; };
      } ];
    };
    models.providers.strata = {
      baseUrl = "http://127.0.0.1:8080/v1";
      api = "openai-completions";
      apiKey = "strata";
      models = [
        (strataModel // {
          id = "qwen3.8-flash-next-iq3_xxs";
          name = "Qwen3.8-Flash-Next IQ3_XXS (Strata)";
        })
        (strataModel // {
          id = "qwen3.8-flash-next-custom-sc117-abliterated-iq3-xxs";
          name = "Qwen3.8-Flash-Next SC117 Abliterated IQ3_XXS (Strata)";
        })
      ];
    };
  };

  # Merge Qwen defaults with existing LM Studio configuration.
  home.activation.configureLocalAi = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    ${pkgs.python3}/bin/python3 ${../scripts/configure-local-ai.py}
  '';

  # Qwen is intentionally not preloaded. LM Studio's JIT loading (enabled in
  # ~/.lmstudio/settings.json, with an idle TTL) loads it on the first request,
  # using the per-model defaults written by configure-local-ai.py above.
}
