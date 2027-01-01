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
    # Canonical model is the 5-bit HT5 checkpoint (closer to bf16 than ht4,
    # and block drafting is its default since 0.24.0). The 4-bit ht4 tree is
    # retained untouched as the rollback sibling /srv/halogen-models/qwen4-ht4.
    modelDir = "/srv/halogen-models/qwen4-ht5";
    modelRepo = "peonist-ai/halogen-qwen4-35b-a3b-ht5";
    modelRevision = "fd3eb2fa8060e78ecc55b1cba819785bb6c047a1";
    checkpointFile = "qwen4-35b-a3b-ht5.hgn";
    # The ht5 repo ships the SHARED lookup table under the ht4 name.
    lookupTableFile = "qwen4-35b-a3b-ht4-ngram.hgn";
    # Same vision-tower name in both repos; unused while enableVision = false.
    visionFile = "qwen4-35b-a3b-vision.hgn";
    # Sampler defaults for the stack. Tuning history: Qwen suggested presence
    # penalty 1.5, which injected stray nonsense in most sessions (persisted
    # through 1.0/0.75) — dialled back to 0.5; if noise returns, remove
    # HALOGEN_THINK_PRESENCE_PENALTY entirely (distinct from the whole-reply
    # repetition penalty). Neither fires without temperature > 0; a request's
    # own sampling fields always win over these defaults.

    #
    # Migration to ht5 is COMPLETE and scripted: see scripts/migrate-halogen-ht5.sh
    # (stop-first because Restart="always" + validate gating crash-loop against a
    # vanished tree mid-move; DRY_RUN=1 previews). Rollback if ever needed: revert
    # this file to the ht4 pins; /srv/halogen-models/qwen4-ht4 (incl. npu subtree moved back) stays intact as the sibling.
    #
    # Topology: the package API binds 0.0.0.0 and this file opens firewall TCP
    # 11435; the server has ZERO auth of its own, so this box's network/firewall
    # boundary is the sole access control — do not widen it casually. Schema
    # leniency (relaxes validation, uncounted keywords) remains OFF; see
    # HALOGEN_SCHEMA_* flags upstream before enabling.
    # HALOGEN_SCHEMA_LENIENT = "1";

    extraEnvironment = {
      HALOGEN_REPETITION_PENALTY = "1.1";
      HALOGEN_THINK_PRESENCE_PENALTY = "0.5";
      HALOGEN_TEMPERATURE = "1.0";
      HALOGEN_TOP_P = "0.95";
      HALOGEN_TOP_K = "20";
      # Int8 attention cache (engine >= 0.18.9): halves per-position KV memory
      # (~14.8 KiB vs ~29.5 bf16), funding the deeper pool below. Replies differ
      # numerically from bf16 but not measurably harmful; swaps orphans the disk
      # cache once (cold re-warm; CACHE_PRUNE_OLD reclaims).
      HALOGEN_KV8 = "1";
      # Positions rounded to the pool's 256 unit; HALOGEN_KV_POOL_FIT may still
      # lower it at startup (logged). Sized so two full-length conversations
      # (2 x 589,824) fit in ~16.5 GiB at int8 — about 25% under the module's
      # bf16 baseline. Concurrency beyond full length rides on KV_SLOTS=8.
      HALOGEN_KV_POOL_POSITIONS = "1179648";
      # 0.23.3+: background-warms the ~19 GiB n-gram table into page cache at
      # lowest I/O priority once the server is up, so post-restart requests do
      # not stall (manual equivalent otherwise: ionice -c3 cat the table file).
      HALOGEN_NGRAM_PREWARM = "1";
      # 0.23.3+: enforce integer min/max/exclusive bounds in response schemas
      # (Qwen4-35B-A3B-only); without it bounds parse but go unchecked.
      HALOGEN_SCHEMA_INT_BOUNDS = "1";
    };
    npu = {
      enable = true;
      models = [ "d3-nano" ];
      xrtPackage = self.packages.${pkgs.stdenv.hostPlatform.system}.xrt-amdxdna;
    };
  };
}
