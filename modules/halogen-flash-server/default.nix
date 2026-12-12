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
    # suggested 1.5, but at that strength the documented side effect
    # (stray nonsense characters in replies) hit most sessions; it
    # persisted through 1.0 and 0.75, so the penalty is dialled down
    # to 0.5. If
    # it still shows, remove this flag entirely — the whole-reply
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
      HALOGEN_THINK_PRESENCE_PENALTY = "0.5";
      HALOGEN_TEMPERATURE = "1.0";
      HALOGEN_TOP_P = "0.95";
      HALOGEN_TOP_K = "20";
      # 8-bit attention cache (engine >= 0.18.9): nearly halves the KV
      # pool's memory, so the 786,432-position pool below settles at
      # ~17 GiB instead of ~34 GiB and the difference goes back to the
      # host — more page cache for the n-gram lookup table (the module's
      # stall warning) and general headroom. Trade-offs, measured
      # upstream: NUMERIC, replies close to but not byte-identical to
      # bf16 (perplexity -0.3% to +0.5%; fact retrieval unchanged at
      # 128k/250k), decode ~0.2-0.6% slower short-context and ~1.7-1.9%
      # at 32k. The disk prompt cache is format-bound, so this switch
      # orphans existing /cache entries once (cold rebuild afterwards;
      # CACHE_PRUNE_OLD reclaims the disk). Kept incompatible with
      # HALOGEN_COMPOSABLE_CONTEXT=1, which is not used here. The freed
      # headroom is spent below: the pool is raised for deeper
      # concurrency.
      HALOGEN_KV8 = "1";
      # Deeper concurrency: with the 8-bit cache above, 1,179,648
      # positions (up from 786,432) settles at roughly the memory the
      # bf16 pool consumed, and admits TWO full-length conversations
      # (524,288 prompt + 65,536 output = 589,824 positions each) at
      # once instead of about 1.3. Realistic sessions sit far below
      # full length, so effective concurrency improves well beyond that.
      # A multiple of 256 (the pool's rounding unit), so no silent
      # resize; KV_POOL_FIT still lowers it at startup if the device
      # budget disagrees, and the startup log reports what it settled
      # on. Slots stay at 3 — positions bind before slots do.
      HALOGEN_KV_POOL_POSITIONS = "1179648";
    };
    npu = {
      enable = true;
      models = [ "d3-nano" ];
      xrtPackage = self.packages.${pkgs.stdenv.hostPlatform.system}.xrt-amdxdna;
    };
  };
}
