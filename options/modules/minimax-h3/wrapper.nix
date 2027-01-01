# Thin wrapper around upstream sd-server for resident MiniMax-H3 video
# generation on missingno, adopted from the vetted proposal in
# .tmp/h3-plan/nix/wrapper/default.nix (full rationale there; the option
# surface lives in ./default.nix and the unit shape in ./unit.nix).
#
# Design rationale (summary — see REPORT.md for the full argument):
#   1. The pinned nixpkgs already ships H3-capable stable-diffusion.cpp
#      (support introduced upstream in commit ea7f0c87cfe4, 2026-08-04, and
#      hardened through the pinned tag master-1203-da1c031 / da1c031c0b1b,
#      2026-12-06). No overlay or source bump is required.
#   2. Upstream sd-server already implements the required runtime shape:
#      loopback HTTP API + asynchronous single-worker job queue
#      (POST /sdcpp/v1/vid_gen, GET /sdcpp/v1/jobs/{id},
#      POST /sdcpp/v1/jobs/{id}/cancel, plus --max-pending-jobs,
#      --completed-ttl-seconds and --weight-residency-ttl).
#      The wrapper therefore delegates execution and NEVER reimplements
#      queueing or backpressure itself.
#   3. Vulkan variant chosen (pkgs.stable-diffusion-cpp-vulkan): coredumps pin
#      the ROCm build's fault INSIDE libamdhip64 7.2.x — HIP stream/queue
#      teardown, NULL+8 SEGV_MAPERR during prompt-encoder graph scheduling on
#      gfx1151/Strix Halo (five identical kernel segfault lines in
#      .tmp/h3-plan/h3-backtrace-report-20261228-173122.log). Vulkan bypasses
#      HIP/KFD entirely (community-preferred on this APU); pkgs.llama-cpp-rocm
#      stays ROCm-based separately. Host-side rebuild verification pending.
#
# Licensing note (neutral, primary-source pointers only):
#   MiniMax-H3 weights are governed by the "MiniMax H3 Community License
#   Agreement" as declared at
#   https://github.com/MiniMax-AI/MiniMax-H3 (README "License" section),
#   whose canonical text is hosted at
#   https://huggingface.co/MiniMaxAI/MiniMax-H3/blob/main/LICENSE.
#   Community write-ups describe territorial restrictions; those readings
#   are UNVERIFIED second-hand summaries and must be checked against the
#   primary agreement before any download or use. See REPORT.md risk R1.
#
# Integrity discipline:
#   Every artefact digest defaults to the sha256 = null sentinel. Deny-then-
#   warn-by-default: the runtime guard HARD-FAILS on missing files, COMPARES
#   against recorded digests where present, and emits a loud UNVERIFIED
#   warning at EVERY start where a digest is unset. Activation should not
#   proceed until the operator populates the digests from the Hugging Face
#   API (SOP in REPORT.md §5.3). No guessed hashes are ever substituted.
#
# Formatting note for future editors: the quoted-heredoc zone inside
# installPhase MUST stay flush-left in the source. Nix multi-line strings
# strip the global minimum indentation, so any shallower line elsewhere would
# shear the heredoc terminator away from column 0 and bash would swallow the
# script as body content.
{
  pkgs,
  lib ? pkgs.lib,

  # Runtime tuning. The defaults reproduce the frozen constants from the
  # proposal, so callers may omit anything they do not wish to vary. The
  # values are echoed through passthru.settings for the evaluation checks.
  host ? "127.0.0.1",
  port ? 1234,
  modelDir ? "/srv/storage/models",
  maxPendingJobs ? 4,
  completedTtlSeconds ? 3600,
  weightResidencyTtlSeconds ? 900,

  # Per-artefact SHA-256 digests, keyed by artefact name (denoiser,
  # textEncoder, videoVae, audioVae). A missing key (or an explicit null)
  # yields the UNVERIFIED sentinel; see the integrity note above.
  digests ? { },

  # Web-UI integration (option A). webUi: a realised UI root whose
  # index.html is served at "/" via --serve-html-path (null = omit the flag
  # and fall back to the server's embedded-UI default, if any). dglDir:
  # --dgl-dir target for DGL editor scripts. outputDir: --output-dir for DGL
  # writes/previews; align it with the unit's ReadWritePaths (the module
  # passes outputsDir/output). --no-media-view is NEVER set: outputs stay
  # browsable by design.
  webUi ? null,
  dglDir ? null,
  outputDir ? null,
  ...
}:
let
  sdcpp = pkgs.stable-diffusion-cpp-vulkan;

  settings = {
    inherit
      host
      port
      modelDir
      maxPendingJobs
      completedTtlSeconds
      weightResidencyTtlSeconds
      ;
  };

  # Frozen facts about the already-present denoiser: preserved exactly as
  # verified during planning; this derivation neither downloads nor
  # re-checksums it.
  denoiser = {
    fileName = "minimax_h3_ref2va_pruned-Q8_0.gguf";
    bytes = 21414002784;
    sha256 = digests.denoiser or null;
  };

  # Companion artefacts. Source repositories are the fixed choices from the
  # research phase; digests await operator retrieval (REPORT.md appendix C
  # records why anonymous egress could not authorise the authoritative
  # LFS OIDs at planning time).
  companionTemplates = {
    textEncoder = {
      fileName = "qwen3vl_32b_minimax_h3-Q4_K_M.gguf";
      sourceRepo = "unsloth/MiniMax-H3-GGUF";
    };
    videoVae = {
      fileName = "minimax_h3_video_vae_fp16.safetensors";
      sourceRepo = "Comfy-Org/MiniMax-H3";
    };
    audioVae = {
      fileName = "minimax_h3_audio_vae_fp32.safetensors";
      sourceRepo = "Comfy-Org/MiniMax-H3";
    };
  };

  # Templates + per-call digest overrides, resolved into the required
  # artefacts manifest entries consumed by the runtime guard.
  requiredArtefacts = lib.mapAttrs' (name: template: {
    inherit name;
    value = template // {
      sha256 = digests.${name} or null;
    };
  }) companionTemplates;

  # Manifest rendered as plain lines ("<absolute-path><TAB><ch64-sha256>|UNVERIFIED>")
  # so the runtime guard needs no JSON parser on the target host.
  manifestLines =
    let
      toLine =
        artefact:
        let
          digest = if artefact.sha256 == null then "UNVERIFIED" else artefact.sha256;
        in
        "${modelDir}/${artefact.fileName}\t${digest}";
      entries = builtins.attrValues requiredArtefacts ++ [
        denoiser
      ];
    in
    # TRAILING NEWLINE IS LOAD-BEARING: the guard consumes the manifest with
    # `while IFS=$'\t' read -r path digest`, which SKIPS a final record that
    # EOFs without a newline — without this append the denoiser (last line)
    # would never be guarded. Regression-tested in
    # .tmp/h3-plan/repo-checks/run-guard-regressions.sh.
    lib.concatStringsSep "\n" (map toLine entries) + "\n";

  manifestFile = pkgs.writeText "minimax-h3-artefacts.manifest" manifestLines;

  # Three-state guard: missing -> hard fail; digest recorded -> sha256sum
  # compare and fail on mismatch; UNVERIFIED -> loud warning on every start.
  # Assumes host-visible coreutils (sha256sum/cut); tighten by baking
  # absolute paths if deployment ever strips the service environment.
  guardScript = pkgs.writeShellScript "minimax-h3-artefact-guard" ''
    set -eu
    manifest="${manifestFile}"
    while IFS=$'\t' read -r path digest; do
      [ -n "$path" ] || continue
      if [ ! -f "$path" ]; then
        echo "minimax-h3 wrapper: required artefact missing: $path" >&2
        exit 1
      fi
      if [ "$digest" != "UNVERIFIED" ]; then
        # NB: sha256sum prints "<hash>  <path>" separated by SPACES; the
        # field extractor must be space-delimited (a TAB-cut would keep the
        # filename glued to the hash and mismatch EVERY recorded digest —
        # caught by run-guard-regressions.sh scenario A).
        actual="$(sha256sum "$path" | cut -d ' ' -f1)"
        if [ "$actual" != "$digest" ]; then
          echo "minimax-h3 wrapper: SHA-256 mismatch for $path" >&2
          echo "  expected: $digest" >&2
          echo "  actual:   $actual" >&2
          exit 1
        fi
      else
        echo "minimax-h3 wrapper: WARNING skipping integrity check (UNVERIFIED): $path" >&2
      fi
    done < "$manifest"
  '';

  # sd-server argv. Ground truth: the pinned rev's argument parser
  # (examples/server/runtime.cpp; unknown arguments abort at parse with
  # "error: unknown argument" from common.cpp — observed live) spells the
  # binding flags "-l, --listen-ip <string>" and "--listen-port <int>";
  # the --host/--port pairing baked by the original proposal was WRONG and
  # killed every start. --model-dir is confirmed present per upstream
  # usage; the queue/residency knobs are carried from the vetted plan
  # (REPORT.md §4) and are PINNED as a literal token list in
  # .tmp/h3-plan/repo-checks/check-wrapper.nix so any future rename fails
  # the evaluation loudly instead of at first boot.
  # Order is stable and pinned by the harness: listen pair, model root,
  # optional UI trio (serve-html/dgl/output), then queue/residency knobs.
  argumentTokens = [
    "--listen-ip"
    host
    "--listen-port"
    (toString port)
    "--model-dir"
    modelDir
  ]
  ++ lib.optionals (webUi != null) [
    "--serve-html-path"
    "${webUi}/index.html"
  ]
  ++ lib.optionals (dglDir != null) [
    "--dgl-dir"
    dglDir
  ]
  ++ lib.optionals (outputDir != null) [
    "--output-dir"
    outputDir
  ]
  ++ [
    "--max-pending-jobs"
    (toString maxPendingJobs)
    "--completed-ttl-seconds"
    (toString completedTtlSeconds)
    "--weight-residency-ttl"
    (toString weightResidencyTtlSeconds)
  ];

  serverInvocation = lib.escapeShellArgs argumentTokens;
in
pkgs.stdenv.mkDerivation {
  pname = "minimax-h3-sd-server-wrapper";
  version = "0.1.0";

  src = null;
  dontUnpack = true;
  dontBuild = true;

  installPhase = ''
        runHook preInstall

        mkdir -p "$out/bin"

        # Quoted heredoc delimiter freezes every runtime-shell token
        # (dollar-paren substitutions, $path, literal tabs) verbatim while Nix
        # still substitutes its own brace-placeholder expressions above.
        # NOTE: heredoc zone kept flush-left — see formatting note in header.
    cat > "$out/bin/minimax-h3-server" <<'MINIMAX_H3_WRAPPER_EOF'
    #!${pkgs.runtimeShell}
    set -eu
    ${guardScript}
    # sd-server needs an ffmpeg binary on PATH for WebM audio muxing (seen
    # 2026-12-28 on the Vulkan build: job errored "WebM audio encoding
    # requires FFmpeg"). Scoped to this wrapper's process environment only.
    export PATH="${pkgs.ffmpeg}/bin:$PATH"
    exec ${sdcpp}/bin/sd-server ${serverInvocation}
    MINIMAX_H3_WRAPPER_EOF

        chmod +x "$out/bin/minimax-h3-server"

        runHook postInstall
  '';

  passthru = {
    inherit
      sdcpp
      requiredArtefacts
      denoiser
      settings
      ;
    backendAttributeName = "stable-diffusion-cpp-vulkan";
    # Literal argv echo for the harness flag-pin assertion (see
    # check-wrapper.nix): renames upstream must fail evaluation, loudly.
    serverArguments = argumentTokens;
    companionSources = lib.mapAttrs (_: template: template.sourceRepo) companionTemplates;
    upstream = {
      repo = "https://github.com/leejet/stable-diffusion.cpp";
      rev = "da1c031c0b1b0d3c4ee1a8fdfaa124be8eb8c723";
      tag = "master-1203-da1c031";
      h3IntroducedIn = "ea7f0c87cfe4c673263b4c201c596c7f1cbe2528";
    };
  };

  meta = {
    description = "Loopback sd-server wrapper for resident MiniMax-H3 Ref2VA generation";
    platforms = [ "x86_64-linux" ];
    # This derivation performs no compilation itself; the substantive build
    # occurs in the inherited stable-diffusion.cpp closure.
  };
}
