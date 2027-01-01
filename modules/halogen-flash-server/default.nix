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
    # Canonical model is the 5-bit HT5 checkpoint (see the playbook below for
    # why, and for the on-disk migration runbook). The 4-bit ht4 tree is
    # retained untouched as the rollback sibling /srv/halogen-models/qwen4-ht4.
    modelDir = "/srv/halogen-models/qwen4-ht5";
    modelRepo = "peonist-ai/halogen-qwen4-35b-a3b-ht5";
    modelRevision = "fd3eb2fa8060e78ecc55b1cba819785bb6c047a1";
    checkpointFile = "qwen4-35b-a3b-ht5.hgn";
    # The ht5 repo ships the SHARED lookup table under the ht4 name.
    lookupTableFile = "qwen4-35b-a3b-ht4-ngram.hgn";
    # Same vision-tower name in both repos; unused while enableVision = false.
    visionFile = "qwen4-35b-a3b-vision.hgn";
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

    # --- Tested-upgrade playbook: package bumped 0.22.4 -> 0.27.1 --------
    #
    # Drift stamp: the engine facts below were verified against upstream
    # CHANGELOG.md and docs/FLAGS.md at v0.27.1 on 2027-01-01; re-verify
    # them at the next upgrade.
    #
    # Engine-side wins that arrived WITH the bump and need no configuration:
    # 0.23.2/0.23.3/0.23.8/0.23.10/0.23.13 sped up Qwen4-35B-A3B prefill,
    # decode and drafting (drafting now covers up to 64 concurrent sessions
    # instead of 8; long prompts gained 4-10%), and with HALOGEN_KV8=1 below
    # the engine reads long prompts straight from the 8-bit cache. 0.26.0
    # also reconnects automatically when the engine connection drops while
    # both are running, and fixes gpu.event_wait exits under load on Linux
    # >= 7.3.9 (this host's kernel lineage) — no knobs for either.
    #
    # WHY HT5 IS NOW CANONICAL (upstream 0.24.0): the 5-bit checkpoint stays
    # closer to the BF16 original (KL divergence 0.035; it picks the same top
    # token 92.3% of the time) and drafts with its block drafter BY DEFAULT
    # (qwen4-35b-a3b-dflash2-ht5-mixed.hgn, auto-discovered beside the
    # checkpoint; HALOGEN_DRAFTER=mtp would opt back to the plain draft
    # head). The 4-bit ht4 checkpoint reads LONGER PROMPTS slightly faster,
    # so it is kept untouched as the rollback sibling: reverting is a
    # modelDir switch back plus moving the npu subtree back (below).
    #
    # Escape hatches kept in reserve (do NOT set without an incident):
    # HALOGEN_SAMPLED_GUMBEL=0 restores the pre-0.23.6 sampling draw (same
    # distribution either way); HALOGEN_TOOL_DEFER=1 restores the pre-0.23.3
    # form by which tool-search-loaded tools reach the model;
    # HALOGEN_DF2_FILE=none disables the block drafter — on ht5 that drafter
    # IS the default (on ht4 it engaged only via HALOGEN_DRAFTER=block), so
    # this is a bigger hammer here than it was there.
    #
    # OPERATOR RUNBOOK for the HT5 switch. The whole ht5 repo carries both
    # draft heads, the shared lookup table and the tokenizer — NO separate
    # manual drafter download is needed. CRITICAL: the NPU sidecar tree
    # (d3-nano) lives INSIDE the model dir (/srv/halogen-models/qwen4/npu)
    # and the service derives its path from modelDir (_hg_npu_dir, plus the
    # tmpfiles rule), so after the switch it looks for
    # /srv/halogen-models/qwen4-ht5/npu — the subtree must be MOVED across.
    # The NPU model is independent of the text checkpoint, so relocating it
    # is safe. Complete EVERY mv step BELOW before activating. A scripted
    # equivalent exists (scripts/migrate-halogen-ht5.sh: stop-if-active,
    # then the moves; DRY_RUN=1 previews it) so future-you need not
    # hand-drive them — the manual commands remain the fallback/documentation.
    #
    # BEFORE YOU START — disk headroom: the OLD ~41 GB ht4 tree and the NEW
    # ~45.6 GB ht5 tree COEXIST on /srv during the download (alongside the
    # 64 GiB cache cap); confirm roughly >= 90 GB free (df -h /srv) first.
    # The renames are same-filesystem moves and cost zero extra disk.
    #   # 1. STOP the service before any tree moves:
    #   sudo systemctl stop halogen-flash-server
    #     (Restart="always" + validate gating on the CURRENT paths: a
    #     mid-migration restart crash-loops against a vanished tree — stop
    #     first, deliberate downtime. Corollary: pre-switch, any start
    #     attempt red-fails validate on the RETIRED paths — expected noise;
    #     staying stopped avoids it.)
    #   # 2. (in progress) whole-repo pull into the staging dir:
    #   hf download peonist-ai/halogen-qwen4-35b-a3b-ht5 \
    #     --revision fd3eb2fa8060e78ecc55b1cba819785bb6c047a1 \
    #     --local-dir /srv/halogen-models/qwen4/new
    #   # 3. promote the new tree to its final sibling name:
    #   mv /srv/halogen-models/qwen4/new /srv/halogen-models/qwen4-ht5
    #   # 4. move the NPU sidecar tree across (BEFORE retiring the old dir):
    #   mv /srv/halogen-models/qwen4/npu /srv/halogen-models/qwen4-ht5/npu
    #   # 5. retire the old 4-bit tree as the rollback sibling:
    #   mv /srv/halogen-models/qwen4 /srv/halogen-models/qwen4-ht4
    #   # 6. activate:
    #   sudo nixos-rebuild switch
    # WHAT TO WATCH after the switch:
    #   - The startup log's memory line: the HT5 file is LARGER on disk than
    #     ht4 (23.4 GB vs 18.4 GB), and HALOGEN_KV_POOL_FIT only ever LOWERS
    #     the configured pool — confirm what it settled on.
    #   - Swapping the checkpoint orphans the existing disk prompt-cache rows
    #     (each engine build/weights file/configuration keeps its own subtree
    #     under HALOGEN_CACHE_DIR): the first conversations re-warm the
    #     cache from cold, and HALOGEN_CACHE_PRUNE_OLD=1 removes the old
    #     ht4 subtree at startup.
    #   - The served model id is unchanged (halogen-qwen4-35b-a3b — upstream
    #     assigns ids per MODEL, not per checkpoint); verify with
    #     curl http://127.0.0.1:11435/v1/models.
    #   - d3-nano answers again (curl the embeddings route, or check the
    #     startup log's NPU lines) — this proves the npu move landed.
    #
    # Skipped capability notes: HALOGEN_CORS_ALLOW_ORIGINS (0.23.3) exists
    # for browser clients — not relevant here, and '*' is refused at
    # startup unless HALOGEN_API_KEY is set. Topology note: with
    # runtime="package" the API hard-binds 0.0.0.0 (serve_api.py; the
    # hostAddress option is oci-only) and this module opens firewall TCP
    # 11435, so on missingno the API is DELIBERATELY reachable beyond
    # loopback — containment rests on this box's network/firewall policy,
    # and because the server has zero auth of its own, that network
    # boundary is the SOLE access control; do not widen it casually.
    # Future capability only: Loom programs (0.23.0+, grown through
    # 0.27.x: in-server packages, /v1/audio/*, /v1/images/*, /v1/3d/*,
    # LoRA adapters via <model>:<adapter>) need separate package downloads
    # and add nothing this coding-agent stack uses today.
    #
    # Optional tier, deliberately LEFT OFF (relaxes validation): uncomment to
    # accept pattern/format keywords in response schemas instead of 400-ing
    # them (0.23.3, Qwen4-only). They are then UNENFORCED: each is named in
    # the request's log line and counted at
    # halogen:schema_keywords_unenforced_total on /metrics.
    #   HALOGEN_SCHEMA_LENIENT = "1";

    extraEnvironment = {
      HALOGEN_REPETITION_PENALTY = "1.1";
      HALOGEN_THINK_PRESENCE_PENALTY = "0.5";
      HALOGEN_TEMPERATURE = "1.0";
      HALOGEN_TOP_P = "0.95";
      HALOGEN_TOP_K = "20";
      # 8-bit attention cache (engine >= 0.18.9): nearly halves the KV
      # pool's per-position memory (~29.5 KiB at bf16 -> ~14.8 KiB at
      # int8), so the module's 786,432-position bf16 baseline (~22 GiB)
      # would settle at ~11 GiB in int8, and the difference goes back to
      # the host — more page cache for the n-gram lookup table (the
      # module's stall warning) and general headroom. Trade-offs, measured
      # upstream: NUMERIC, replies close to but not byte-identical to
      # bf16 (perplexity -0.3% to +0.5%; fact retrieval unchanged at
      # 128k/250k), decode ~0.2-0.6% slower short-context and ~1.7-1.9%
      # at 32k. The disk prompt cache is format-bound, so this switch
      # orphans existing /cache entries once (cold rebuild afterwards;
      # CACHE_PRUNE_OLD reclaims the disk). Kept incompatible with
      # HALOGEN_COMPOSABLE_CONTEXT=1, which is not used here. The freed
      # headroom is spent below: the pool is raised to 1,179,648 positions
      # (~16.5 GiB int8), paired with the module's HALOGEN_KV_SLOTS=8
      # default.
      HALOGEN_KV8 = "1";
      # Deeper concurrency: with the 8-bit cache above (~14.8 KiB/position),
      # 1,179,648 positions — exactly TWO full-length conversations
      # (524,288 prompt + 65,536 output = 589,824 positions each) — settles
      # at ~16.5 GiB, about 25% BELOW the ~22 GiB the bf16 786,432-position
      # baseline consumed, while admitting two conversations instead of
      # about 1.3. Realistic sessions sit far below full length, so
      # effective concurrency improves well beyond that.
      # A multiple of 256 (the pool's rounding unit), so no silent
      # resize; KV_POOL_FIT still lowers it at startup if the device
      # budget disagrees, and the startup log reports what it settled
      # on. Full-length residency is bound by the POSITIONS (about two
      # conversations of 524,288 + 65,536), not by the slot count: the
      # module pins HALOGEN_KV_SLOTS=8, which multiplies the throughput
      # of the many shorter-than-full-length agent sessions this host
      # actually serves.
      HALOGEN_KV_POOL_POSITIONS = "1179648";
      # 0.23.3, recommended-optional, ENABLED here: once the server is up
      # the engine reads the ~19.1 GiB (20,480,459,136 bytes) n-gram lookup
      # table into the page cache in the background at the lowest CPU/disk
      # priority, capped to free memory minus 4 GiB, so the first requests
      # after a restart do not stall on the disk. Valuable on this
      # restart-prone agent host; it never delays a start or a request
      # either way (without it, the manual equivalent is ionice -c3 cat
      # over the table file). The ht5 repo ships this SAME table file.
      HALOGEN_NGRAM_PREWARM = "1";
      # 0.23.3, ENABLED: enforce minimum/maximum/exclusiveMinimum/
      # exclusiveMaximum bounds on integers in response schemas
      # (upstream: Qwen4-35B-A3B only, which is what this host serves). A
      # strictness win for the agent stack's tool calling, performance
      # neutral; without it those bounds are accepted but unenforced.
      HALOGEN_SCHEMA_INT_BOUNDS = "1";
    };
    npu = {
      enable = true;
      models = [ "d3-nano" ];
      xrtPackage = self.packages.${pkgs.stdenv.hostPlatform.system}.xrt-amdxdna;
    };
  };
}
