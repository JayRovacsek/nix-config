# Declarative management of the resident MiniMax-H3 video generator on
# missingno, following the options/modules/halogen-flash-server split: this
# file holds both the declarations and the implementation, while
# ../../modules/minimax-h3 merely imports it. Disabling this service has no
# effect on any other service (notably halogen-flash-server).
#
# The engine is pkgs.stable-diffusion-cpp-rocm from the flake's pinned
# nixpkgs (H3 support since upstream ea7f0c87cfe4), reached through the thin
# sd-server launcher in ./wrapper.nix; the unit shape is assembled by
# ./unit.nix. Research provenance, licensing caveats and the blocked-hash
# evidence log live in .tmp/h3-plan/REPORT.md.
#
# ACTIVATION GATES (per REPORT.md §6.4 / §5.3, deliberate by design):
#   1. Licence: retrieve and have counsel-reviewed the MiniMax H3 Community
#      License Agreement from the primary source before ANY download/use.
#   2. Integrity: populate every null sentinel digest in the
#      services.minimax-h3.*Sha256 options from the Hugging Face API per the
#      §5.3 SOP. Until then the module emits a loud evaluation WARNING and
#      the runtime guard degrades to warning-only per artefact.
# Enabling without both cleared is an operator decision, made impossible to
# stumble into: the module is disabled by default and the host must opt in
# explicitly.
#
# DECISIVE PROVENANCE (deliberately inlined so nothing essential lives only
# in git-ignored scratch; mirrored in ./wrapper.nix passthru.upstream):
#   * engine pinned upstream rev da1c031c0b1b0d3c4ee1a8fdfaa124be8eb8c723
#     (nixpkgs tag master-1203-da1c031; flake nixpkgs pin cdaea047…), H3
#     support introduced at ea7f0c87cfe4c673263b4c201c596c7f1cbe2528;
#   * weights licence: "MiniMax H3 Community License Agreement" per
#     https://github.com/MiniMax-AI/MiniMax-H3 (canonical text:
#     huggingface.co/MiniMaxAI/MiniMax-H3 LICENSE). Community write-ups
#     allege TERRITORIAL restrictions — UNVERIFIED second-hand readings;
#     the primary agreement governs, retrieve before download/use;
#   * digest-retrieval SOP: REPORT.md §5.3 (operationally mirrored by the
#     null-sentinel option surface + runtime three-state guard).
#   * canonical identity (listen port, storage roots): recorded once at
#     common/config.nix services.minimax-h3 and consumed as the option
#     defaults below — no competing literals on the service path (inert
#     builder-example fallbacks in ./wrapper.nix aside).
{
  config,
  lib,
  pkgs,
  self,
  ...
}:
let
  cfg = config.services.minimax-h3;

  # Canonical identity record (shared inventory): port and storage roots are
  # sourced from HERE, never retyped per host — host files supply only the
  # per-host policy (enable, bind target, the external-bind acknowledgement).
  inv = self.common.config.services.minimax-h3;

  # Artefact identities for the digest options. Their immutable metadata
  # (file names, source repositories, frozen byte count) lives in
  # ./wrapper.nix and is deliberately NOT duplicated here.
  artefactNames = [
    "denoiser"
    "textEncoder"
    "videoVae"
    "audioVae"
  ];

  resolvedDigests = {
    denoiser = cfg.denoiserSha256;
    textEncoder = cfg.textEncoderSha256;
    videoVae = cfg.videoVaeSha256;
    audioVae = cfg.audioVaeSha256;
  };

  unverified = lib.filter (n: resolvedDigests.${n} == null) artefactNames;

  # Web-UI integration (option A): the UI derivation is built from the
  # ENGINE package's own src attribute (single pinned source, see
  # ./frontend.nix). The knob defaults to true — the UI is the point of
  # option A — but everything below sits behind the service's mkIf(enable)
  # gate, so with the service disabled the derivation is never forced and
  # never enters any closure (harness-asserted inertness).
  webUiPackage = if cfg.webUi.enable then import ./frontend.nix { inherit pkgs lib; } else null;
  dglDir = "${toString cfg.outputsDir}/dgl";
  outputDir = "${toString cfg.outputsDir}/output";

  # Constructed lazily: under enable = false none of this is ever forced,
  # keeping evaluation inert on every host, architecture and check path.
  package = import ./wrapper.nix {
    inherit pkgs lib;
    inherit (cfg) host;
    inherit (cfg) port;
    modelDir = toString cfg.modelsDir;
    inherit (cfg) maxPendingJobs;
    inherit (cfg) completedTtlSeconds;
    inherit (cfg) weightResidencyTtlSeconds;
    digests = resolvedDigests;
    webUi = if cfg.webUi.enable then webUiPackage else null;
    dglDir = if cfg.webUi.enable then dglDir else null;
    outputDir = if cfg.webUi.enable then outputDir else null;
  };

  unit = import ./unit.nix {
    inherit lib;
    inherit package;
    modelsDir = toString cfg.modelsDir;
    denoiserFile = package.passthru.denoiser.fileName;
    outputsDir = toString cfg.outputsDir;
    inherit (cfg) memoryCeilingMiB;
  };
in
{
  options.services.minimax-h3 = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Whether to run the MiniMax-H3 Ref2VA video generator
        (stable-diffusion.cpp sd-server, bound to {option}`services.minimax-h3.host`).

        Disabled by default. Before enabling, clear BOTH activation gates
        recorded in .tmp/h3-plan/REPORT.md: the licence review (§6.4, risk
        R1 — primary-source agreement text) and the artefact-integrity
        digests (§5.3 SOP — replace every UNVERIFIED sentinel, or accept
        the loudly-warned degraded guard knowingly).
      '';
    };

    host = lib.mkOption {
      type = lib.types.str;
      default = "127.0.0.1";
      description = ''
        Interface sd-server binds to. Loopback only: the API has no auth,
        so the bind address IS the access control (mirrors
        halogen-flash-server's stance). Candidates ruled out by prior
        decision and kept clear: 8080 (headscale), 11434 (ollama client
        convention), 11435 (halogen-flash-server) and the missingno 36xxx
        range.
      '';
    };

    allowExternalBindAck = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Safety interlock: acknowledges an intentional NON-loopback bind,
        which additionally requires a reviewed firewall plan. Left false,
        an evaluation assertion fails on any {option}`services.minimax-h3.host`
        other than 127.0.0.1 — exposure is never implicit.
      '';
    };

    port = lib.mkOption {
      type = lib.types.port;
      default = inv.port;
      defaultText = lib.literalExpression "self.common.config.services.minimax-h3.port";
      description = ''
        TCP port for the loopback API. Mandatory pre-flight before
        activation: verify no listener collision on the target host, e.g.
        `ss -ltn '( sport = :{option}`services.minimax-h3.port` )'`. Any
        change also invalidates queued client configuration — coordinate a
        restart window.
      '';
    };

    modelsDir = lib.mkOption {
      type = lib.types.str;
      default = inv.modelsDir;
      defaultText = lib.literalExpression "self.common.config.services.minimax-h3.modelsDir";
      description = ''
        Directory holding all four MiniMax-H3 artefacts (denoiser plus the
        three companions). Placed out of band, out of reach of the unit
        sandbox: the artefact guard reads the files at every start and the
        H3 server stream-reads them during jobs.
      '';
      example = "/srv/storage/models";
    };

    outputsDir = lib.mkOption {
      type = lib.types.str;
      default = inv.outputsDir;
      defaultText = lib.literalExpression "self.common.config.services.minimax-h3.outputsDir";
      description = ''
        Working and output directory for finished media. Created via
        systemd-tmpfiles and the ONLY location the hardened unit may write
        to (ReadWritePaths).
      '';
      example = "/srv/storage/outputs/minimax-h3";
    };

    webUi = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = ''
          Serve the packaged upstream Web UI (leejet/sdcpp-webui, built by
          ./frontend.nix from the ENGINE package's own src — single pinned
          source, zero rev drift) at the root URL via --serve-html-path,
          with DGL editor scripts under <outputsDir>/dgl (--dgl-dir) and
          DGL writes/previews aligned to <outputsDir>/output
          (--output-dir). Media browsing stays ON: --no-media-view is
          deliberately never set. INERT while
          services.minimax-h3.enable = false — the wrapper/UI derivations
          are only forced inside the service's mkIf gate, so no UI path
          ever leaks into a disabled host's closure.
        '';
      };
    };

    denoiserSha256 = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = ''
        SHA-256 of {file}`denoiserFile` in
        {option}`services.minimax-h3.modelsDir`. Null (default) is the
        deliberate UNVERIFIED sentinel: existence is checked but no digest
        comparison runs, with a loud warning at every start. Retrieve the
        authoritative digest from the Hugging Face API (REPORT.md §5.3);
        never substitute a guessed hash. The frozen byte count observed
        during planning: 21414002784.
      '';
    };

    textEncoderSha256 = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = ''
        SHA-256 of the text-encoder GGUF
        (unsloth/MiniMax-H3-GGUF, file per ./wrapper.nix). Null means the
        UNVERIFIED sentinel — see {option}`services.minimax-h3.denoiserSha256`.
      '';
    };

    videoVaeSha256 = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = ''
        SHA-256 of the fp16 video VAE safetensors
        (Comfy-Org/MiniMax-H3). Null means the UNVERIFIED sentinel — see
        {option}`services.minimax-h3.denoiserSha256`.
      '';
    };

    audioVaeSha256 = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = ''
        SHA-256 of the fp32 audio VAE safetensors
        (Comfy-Org/MiniMax-H3). Null means the UNVERIFIED sentinel — see
        {option}`services.minimax-h3.denoiserSha256`.
      '';
    };

    maxPendingJobs = lib.mkOption {
      type = lib.types.ints.positive;
      default = 4;
      description = ''
        Admission cap of the upstream async queue; the single worker drains
        strictly one job at a time. Higher caps only deepen the backlog.
        Positive-only by design: an admission cap of zero admits nothing,
        which upstream rejects/ignores rather than usefully stalling — a
        paused server is better expressed by disabling the unit outright.
      '';
    };

    completedTtlSeconds = lib.mkOption {
      type = lib.types.ints.positive;
      default = 3600;
      description = ''
        Lifetime of completed-job bookkeeping in seconds (upstream pruning).
      '';
    };

    weightResidencyTtlSeconds = lib.mkOption {
      type = lib.types.ints.positive;
      default = 900;
      description = ''
        How long loaded weights stay resident after use before eviction
        (upstream --weight-residency-ttl). This frees RAM between jobs;
        keep it comfortably below any future memory ceiling.
      '';
    };

    memoryCeilingMiB = lib.mkOption {
      type = lib.types.nullOr lib.types.ints.positive;
      default = null;
      description = ''
        OPTIONAL systemd MemoryMax ceiling in MiB. ADVISORY OFF by default:
        the 128 GiB budget is shared with
        services.halogen-flash-server, so set this only from MEASURED RSS/
        VRAM telemetry, never by guesswork. While unset the unit carries no
        resource directive at all.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    warnings = lib.optionals (unverified != [ ]) [
      ''
        services.minimax-h3: enabling with UNVERIFIED artefact digest(s): ${lib.concatStringsSep ", " unverified}. The runtime guard existence-checks those files but skips digest
        comparison, warning on every start. Retrieve authoritative SHA-256
        OIDs from the Hugging Face API (REPORT.md §5.3 SOP), populate the
        corresponding *.Sha256 options, and confirm the licence review
        (REPORT.md §6.4) before treating generation as production-grade.
      ''
    ];

    assertions = [
      {
        assertion = cfg.host == "127.0.0.1" || cfg.allowExternalBindAck;
        message = ''
          services.minimax-h3: host = "${cfg.host}" is not loopback, and
          allowExternalBindAck is not set. The MiniMax-H3 API carries no
          authentication; expose it only behind a deliberately reviewed
          firewall/tailscale plan. See ./default.nix notes and
          .tmp/h3-plan/REPORT.md.
        '';
      }
    ];

    systemd.services.minimax-h3 = unit;

    # Materialise the (otherwise invisible-to-the-sandbox) output tree and
    # the DGL script/workspace directory beneath it.
    systemd.tmpfiles.rules = [
      "d ${toString cfg.outputsDir} 0755 root root -"
    ]
    ++ lib.optionals cfg.webUi.enable [
      "d ${dglDir} 0755 root root -"
    ];
  };
}
