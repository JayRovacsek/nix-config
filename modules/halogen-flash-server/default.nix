{ self, pkgs, ... }:
{
  imports = [ ../../options/modules/halogen-flash-server ];

  networking.firewall.allowedTCPPorts = [ 11435 ];

  services.halogen-flash-server = {
    enable = true;
    enableVision = false;
    hostAddress = "0.0.0.0";
    # Run the nix-built package directly instead of the upstream OCI image.
    runtime = "package";
    applyRecommendedSystemSettings = true;
    checkpointFile = "qwen4-35b-a3b-ht4.hgn";
    modelDir = "/srv/halogen-models/qwen4";
    modelRepo = "peonist-ai/halogen-qwen4-35b-a3b-ht4";
    visionFile = "qwen4-35b-a3b-vision.hgn";
    lookupTableFile = "qwen4-35b-a3b-ht4-ngram.hgn";
    # Repetition penalty for sampled requests, akin to llama.cpp's
    # repeat_penalty: the engine's vLLM-style rule scales down every token
    # already present in the prompt or the reply. Plus a thinking-only
    # presence penalty (halogen >= 0.22.3, Qwen4-35B-A3B only): the same
    # anti-repetition pressure applied solely while the model is inside its
    # thinking block, leaving the final answer and tool calls unpunished —
    # aimed at long agent sessions that loop in their reasoning. Qwen
    # suggests 1.5, but at that strength the documented side effect
    # (stray Chinese text in replies) hit most sessions; 1.0 still
    # showed it, so the penalty is dialled down to 0.75. If the side
    # effect persists, remove this flag entirely — the whole-reply
    # repetition penalty above is a different mechanism and is not
    # implicated. Both penalties are sampler-only, so the
    # Qwen-recommended sampling profile (generation_config.json:
    # temperature 1.0, top_p 0.95, top_k 20) is set alongside; without a
    # temperature above 0 neither ever fires. Note this moves every
    # temperature-less request off the greedy path for all clients of the
    # server; a request that sends its own sampling fields still wins over
    # these defaults. A request that sends no presence_penalty of its own
    # is the only one the thinking penalty applies to.
    extraEnvironment = {
      HALOGEN_REPETITION_PENALTY = "1.1";
      HALOGEN_THINK_PRESENCE_PENALTY = "0.75";
      HALOGEN_TEMPERATURE = "1.0";
      HALOGEN_TOP_P = "0.95";
      HALOGEN_TOP_K = "20";
    };
    npu = {
      enable = true;
      models = [ "d3-nano" ];
      xrtPackage = self.packages.${pkgs.stdenv.hostPlatform.system}.xrt-amdxdna;
    };
  };
}
