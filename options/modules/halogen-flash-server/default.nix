# Declarative management of halogen-flash-server, the Qwen-family inference
# server for AMD Strix Halo: the engine is picked from the .hgn checkpoint
# it serves (Qwen3.8-Flash-Next by default; Qwen3.8-27B since 0.21.0 and
# Qwen4-35B-A3B since 0.22.0 by naming theirs). Two runtimes are
# supported: "oci" runs the pinned upstream image through
# virtualisation.oci-containers on the podman backend (the declarative
# migration of the loose docker-compose.yml), and "package" runs a
# nix-built halogen-flash-server binary directly via systemd. The module
# is self-sufficient: the oci runtime enables rootful
# podman itself and does not touch virtualisation.docker. Following the repo
# dragonwilds-server split, this options file holds both the declarations and
# the implementation; ../../modules/halogen-flash-server merely imports it
# and enables it.
#
# Upstream reference example (structure/idioms):
#   https://github.com/ruebenramirez/systems/blob/69c57554d15e3a8df42c7e89c196e76ad40c1975/nix/machines/fwai0/services/halogen-flash-server.nix
#
# Rationale: manage the server declaratively via NixOS rather than an
# ad-hoc compose file (supply-chain documentation per repo policy).
{
  config,
  lib,
  pkgs,
  self,
  ...
}:
let
  cfg = config.services.halogen-flash-server;

  # The oci runtime mounts modelDir/cacheDir at fixed in-container paths and
  # publishes the API on containerPort (mapped to hostAddress:hostPort); the
  # package runtime runs the binary on the host, so the same values are
  # referenced directly.
  modelsPrefix = if cfg.runtime == "oci" then "/models" else cfg.modelDir;
  cachePrefix = if cfg.runtime == "oci" then "/cache" else cfg.cacheDir;
  apiPort = if cfg.runtime == "oci" then cfg.containerPort else cfg.hostPort;

  # The XRT tree the NPU sidecar expects: a store path when npu.xrtPackage is
  # set (e.g. this flake's vendored xrt-amdxdna), otherwise the host directory
  # named by npu.xrtDir. Used for XILINX_XRT (both runtimes) and, on oci, the
  # read-only volume mount. The package runtime no longer needs a tmpfiles
  # symlink: its entrypoint already rewrites /opt/xilinx/xrt to the store path.
  xrtSource =
    if cfg.npu.xrtPackage != null then "${cfg.npu.xrtPackage}/opt/xilinx/xrt" else cfg.npu.xrtDir;

  defaultEnvironment = {
    HALOGEN_API_PORT = builtins.toString apiPort;
    # Conversations generating at once. The engine's own default is 4, but
    # Qwen4-35B-A3B serves 8 by default since 0.23.3 (the published images
    # 0.23.0-0.23.2 lagged at 4); this pin historically held it at 3. A slot
    # costs about 115 MB of host memory before 0.20.5 and about half that
    # since, so 8 slots are cheap; full-length residency is bounded by
    # KV_POOL_POSITIONS, not by the slot count (see the note there). Upstream
    # documents raising it to 16 or 32 only with a correspondingly deeper
    # pool — 8 suits the ~1.2M-position pools this module serves well.
    HALOGEN_KV_SLOTS = "8";
    # 512k context window. Qwen4-35B-A3B's native context is 1M, but halogen's
    # docs require static YaRN for any context past 262,144 (the engine default);
    # factor 2 covers up to 262,144 x 2 = 524,288. YaRN rescales RoPE at every
    # position (measured perplexity +0.4-0.6% at 1k-32k, ~10% slower speculative
    # decoding at 8k-30k) — a quality/speed trade for the longer window.
    HALOGEN_CTX = "524288";
    HALOGEN_ROPE_YARN = "2";
    # The KV pool is the memory knob. At bf16 it costs ~29.5 KiB/position,
    # so the 786,432-position baseline is ~22 GiB and holds one full-length
    # request (524,288 prompt + 65,536 output = 589,824) with 196,608
    # positions spare. A larger pool leaves less host RAM for the n-gram
    # lookup table's page cache; the docs warn of minutes-long stalls below
    # ~10 GiB left. HALOGEN_KV_POOL_FIT (default on) lowers it further if
    # the device budget cannot hold it. This is a conservative baseline:
    # host deployments routinely override it through extraEnvironment, which
    # is merged OVER these defaults (later wins), so a stray value here
    # cannot shadow a host's choice. missingno's Qwen4 host pairs
    # HALOGEN_KV8=1 (~14.8 KiB/position) with 1,179,648 positions: ~16.5
    # GiB — about 25% BELOW this bf16 baseline's ~22 GiB, while admitting
    # TWO full-length conversations (1,179,648 = 2 x 589,824) instead of
    # about 1.3.
    HALOGEN_KV_POOL_POSITIONS = "786432";
    HALOGEN_REASONING_EFFORT = "low"; # unset == the template's xhigh
    HALOGEN_MAX_TOKENS_DEFAULT = "32768"; # budget when a request sends none (hard cap 65536)
    HALOGEN_CACHE_DIR = cachePrefix;
    HALOGEN_CACHE_DISK_GIB = "64";
    HALOGEN_CACHE_PRUNE_OLD = "1"; # else every upgrade leaves a 30-60 GB subtree behind
    # Codified from checkpointFile: the oci runtime mounts modelDir read-only
    # at /models, so the file name interpolates under that prefix; the package
    # runtime reads it from modelDir directly. Set explicitly rather than left
    # to the engine's default so it can never drift from the artefact the
    # validation units gate on. The engine also AUTO-DISCOVERS companion
    # drafting heads beside the checkpoint, but WHICH head engages by
    # default varies per checkpoint family — pull accordingly, or a
    # 305-510 MB download may sit idle: on the 4-bit ht4 tree the draft head
    # has been the default since 0.23.13, and the mixed block drafter
    # qwen4-35b-a3b-dflash2-mixed.hgn (305 MB) engages only with
    # HALOGEN_DRAFTER=block; on the 5-bit ht5 tree the block drafter
    # qwen4-35b-a3b-dflash2-ht5-mixed.hgn (305 MB) IS the default since
    # 0.24.0 (HALOGEN_DRAFTER=mtp opts back to the draft head). The older
    # Qwen4 drafter-v2 head (0.22.4) is superseded by both. Absence of any
    # companion degrades drafting gracefully to the previous release's
    # speed rather than failing, and no flag names the files, so the package
    # runtime (which sets no HALOGEN_DOWNLOAD) relies on the operator
    # having pulled the whole repo or the companions that matter for its
    # checkpoint — see the modules/ host notes.
    HALOGEN_CHECKPOINT = "${modelsPrefix}/${cfg.checkpointFile}";
  }
  // lib.optionalAttrs cfg.enableVision {
    # Path form of the flag (the engine also accepts `1` to auto-discover the
    # file beside the checkpoint); interpolated so it can never drift from the
    # validated artefact.
    HALOGEN_VISION_TOWER = "${modelsPrefix}/${cfg.visionFile}";
  }
  // lib.optionalAttrs cfg.npu.enable {
    # The entrypoint reads the sidecar's model list from HALOGEN_NPU_MODELS
    # and looks for the files under _hg_npu_dir (its own default is
    # /models/npu, which only exists on the oci runtime). Setting the prefix
    # explicitly covers both runtimes; on oci it matches the mount point.
    HALOGEN_NPU_MODELS = lib.concatStringsSep "," cfg.npu.models;
    _hg_npu_dir = "${modelsPrefix}/npu";
    # XRT's module_loader finds the shim and its driver plugins (including
    # libxrt_driver_xdna.so.2) via XILINX_XRT, falling back to the prefix
    # baked into libxrt_coreutil.so — the xrt derivation's store path, whose
    # lib/ lacks the plugin (only the join holds coreutil and the plugin in
    # one directory). Without this the NPU is never registered and
    # halogen-npu dies with "No such device with index '0'". On oci the
    # value is the container's mount point instead of the store path.
    XILINX_XRT = if cfg.runtime == "oci" then "/opt/xilinx/xrt" else xrtSource;
  };

  # Gates the server unit: catches empty/partial `hf download` results before
  # the engine starts. Complements the service unit's AssertPathExists
  # (existence only) by also failing on zero-byte artefacts and logging each
  # file's size for the record. The vision file is validated only when
  # enableVision is set — text-only hosts must not be blocked by it.
  requiredArtefacts = [
    "${cfg.modelDir}/${cfg.checkpointFile}"
    "${cfg.modelDir}/${cfg.lookupTableFile}"
  ]
  ++ lib.optionals cfg.enableVision [ "${cfg.modelDir}/${cfg.visionFile}" ];

  # The hint's exclude globs skip the stock repo's superseded w4b and
  # experimental ht43 checkpoints (tens of GB each); they match nothing on
  # derivative repos, which is harmless. Derivatives may also need companion
  # files from a different repo — see modelRepo.
  validateScript = pkgs.writeShellScript "halogen-flash-server-validate" ''
    set -euo pipefail
    echo "halogen: pinned model revision: ${cfg.modelRevision}"
    for f in ${lib.escapeShellArgs requiredArtefacts}; do
      if [ ! -s "$f" ]; then
        echo "halogen: missing or empty model artefact: $f" >&2
        echo "halogen: e.g. pull with: hf download ${cfg.modelRepo} --revision ${cfg.modelRevision} --local-dir ${cfg.modelDir} --exclude 'qwen38-flash-next-w4b*' --exclude '*ht43*'" >&2
        echo "halogen: also pull any companion draft heads the model card names (the engine auto-discovers them beside the checkpoint). The exclude globs above suit the stock Flash-Next repo and match nothing on derivative repos — harmless there." >&2
        exit 1
      fi
      echo "halogen: $f is $(stat -c %s "$f") bytes"
    done
  '';

  # The unit the validate oneshot gates, per runtime: the podman backend
  # prefixes container units with "podman-"; the package runtime's unit is
  # the systemd service defined below.
  serverUnit =
    if cfg.runtime == "oci" then
      "podman-halogen-flash-server.service"
    else
      "halogen-flash-server.service";
in
{
  # The reusable Strix Halo tuning baseline is imported unconditionally so its
  # options are always declared; its config is gated by hardware.strix-halo
  # .enable below (the module system forbids referencing config in imports,
  # so a conditional import is not possible).
  imports = [ ../hardware/strix-halo ];

  options.services.halogen-flash-server = {
    enable = lib.mkEnableOption "halogen-flash-server inference server";

    runtime = lib.mkOption {
      type = lib.types.enum [
        "oci"
        "package"
      ];
      default = "oci";
      description = ''
        How the server is delivered: "oci" runs the pinned container image
        through virtualisation.oci-containers (podman); "package" runs a
        nix-built halogen-flash-server binary directly via systemd.
      '';
    };

    package = lib.mkOption {
      type = lib.types.package;
      default = self.packages.${pkgs.stdenv.hostPlatform.system}.halogen-flash-server;
      defaultText = lib.literalExpression "self.packages.\${pkgs.stdenv.hostPlatform.system}.halogen-flash-server";
      description = ''
        The halogen-flash-server package to run when runtime is "package".
        Defaults to this flake's own package; set to any derivation providing
        bin/halogen-flash-server to serve a different build. Unused by the
        "oci" runtime.
      '';
    };

    version = lib.mkOption {
      type = lib.types.str;
      # Pin exactly; never :latest. Follows the package's version so the
      # image tag and the vendored package can never drift apart; override
      # to pin the image to a different release.
      default = cfg.package.version;
      defaultText = lib.literalExpression "cfg.package.version";
      description = "Version of the halogen-flash-server container image (oci runtime only).";
    };

    modelRepo = lib.mkOption {
      type = lib.types.str;
      default = "peonist-ai/halogen-qwen3.8-flash-next";
      description = ''
        Hugging Face repository the model artefacts are pulled from; recorded
        in the validation hint. Derivative checkpoints may publish only their
        own checkpoint and still take the lookup table, tokenizer and vision
        tower from peonist's repository — check the derivative's model card
        and pull each companion file from its stated source.
      '';
    };

    modelRevision = lib.mkOption {
      type = lib.types.str;
      default = "647e3814953e8435d58f5d5aa13b97aca85a7d93";
      description = ''
        Pinned Hugging Face revision of modelRepo carrying the checkpoint and
        lookup table, recorded so the model pull can be validated and
        reproduced. The revision must be a head of modelRepo ITSELF — the
        stock default pairs with the stock Flash-Next repository, and a
        deployment pointing at a derivative repository must pin that
        repository's own revision.
      '';
    };

    checkpointFile = lib.mkOption {
      type = lib.types.str;
      default = "qwen38-flash-next-v2.hgn";
      description = ''
        Checkpoint file name within modelDir. Served to the engine as
        HALOGEN_CHECKPOINT=/models/<name>; the engine's own default matches
        the stock v2 file, so pointing this at a derivative's file name is
        how that derivative gets served instead. The validation artefacts
        assume the v2 layout (checkpoint + n-gram table); the older w4b
        checkpoint additionally needs a <name>.overlay.hgn sidecar and is
        not covered by these checks.
      '';
    };

    visionFile = lib.mkOption {
      type = lib.types.str;
      default = "qwen38-flash-next-vision.hgn";
      description = ''
        Vision tower file name within modelDir. Served as
        HALOGEN_VISION_TOWER=/models/<name> when enableVision is set.
      '';
    };

    lookupTableFile = lib.mkOption {
      type = lib.types.str;
      default = "qwen38-flash-next-ngram.hgn";
      description = ''
        N-gram lookup table file name within modelDir. The engine reads it
        beside the checkpoint (docs/FLAGS.md); the name is not a supported
        flag, so it is validated as a required artefact rather than passed
        through. Derivatives ship their own table (e.g. Qwen4's
        qwen4-35b-a3b-ht4-ngram.hgn), so point this at the matching file.
      '';
    };

    enableVision = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Enable the optional vision tower (the file named by visionFile) so
        the server can read images. When false the server is text-only; text
        behaviour is byte-identical either way. The vision file must be pulled
        beside the checkpoint when this is enabled.
      '';
    };

    npu = {
      enable = lib.mkEnableOption "the NPU sidecar (small models on the Ryzen AI NPU)";

      models = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ ];
        example = [
          "embeddinggemma-2"
          "qwen3-embedding-0.6b"
        ];
        description = ''
          NPU model ids, or /models/<dir> paths for your own converted
          checkpoints, joined into HALOGEN_NPU_MODELS. Files for known ids
          live under modelDir/npu/<id>/ (fetched by the image's
          HALOGEN_DOWNLOAD, or pre-pulled from peonist-ai/halogen-npu-<id>
          when running the package runtime); the entrypoint checksums them
          at start.
        '';
      };

      device = lib.mkOption {
        type = lib.types.str;
        default = "/dev/accel/accel0";
        description = ''
          Host NPU device node, passed through to the container's fixed
          /dev/accel/accel0 by the oci runtime. The package runtime's
          entrypoint hardcodes this path, so the option only takes effect
          on the oci runtime.
        '';
      };

      xrtDir = lib.mkOption {
        type = lib.types.str;
        default = "/opt/xilinx/xrt";
        description = ''
          Host XRT directory mounted read-only into the container by the oci
          runtime. On the package runtime it only feeds XILINX_XRT (the
          entrypoint's /opt/xilinx/xrt preflight is rewritten to the package's
          own vendored XRT at build time). Ignored when xrtPackage is set.
        '';
      };

      xrtPackage = lib.mkOption {
        type = lib.types.nullOr lib.types.package;
        default = null;
        example = lib.literalExpression "self.packages.x86_64-linux.xrt-amdxdna";
        description = ''
          A derivation providing opt/xilinx/xrt (XRT with the amdxdna NPU
          plugin) to use instead of the host path in xrtDir. When set, the
          package runtime points XILINX_XRT at it (its entrypoint's
          /opt/xilinx/xrt preflight is rewritten to the package's own vendored
          XRT at build time), and the oci runtime mounts it read-only at that
          path, so hosts without a distro XRT install (nixpkgs has none) still
          satisfy the entrypoint's /opt/xilinx/xrt/lib check.
        '';
      };
    };

    applyRecommendedSystemSettings = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Import the reusable hardware/strix-halo tuning baseline (kernel
        params + ROCm env) alongside the engine.
      '';
    };

    modelDir = lib.mkOption {
      type = lib.types.str;
      default = "/srv/halogen-models";
      description = "Host directory holding the model weights, mounted read-only at /models by the oci runtime.";
    };

    cacheDir = lib.mkOption {
      type = lib.types.str;
      default = "/srv/halogen-cache";
      description = "Host directory for the on-disk KV cache, mounted at /cache by the oci runtime.";
    };

    hostAddress = lib.mkOption {
      type = lib.types.str;
      default = "127.0.0.1";
      description = ''
        Address to bind the published port on (oci runtime only). The API has
        no auth of its own, so the network is the access control — keep this
        loopback-bound. The package runtime's API always binds 0.0.0.0
        (serve_api.py hardcodes --host 0.0.0.0), so restrict access with the
        firewall when using it.
      '';
    };

    hostPort = lib.mkOption {
      type = lib.types.port;
      default = 11435;
      description = "Host port the API is published on.";
    };

    containerPort = lib.mkOption {
      type = lib.types.port;
      default = 8731;
      description = "Port the server listens on inside the container (oci runtime only).";
    };

    extraEnvironment = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      default = { };
      description = "Extra HALOGEN_* environment variables, merged over the defaults.";
    };
  };

  config = lib.mkIf cfg.enable (
    lib.mkMerge [
      # Runtime-independent settings.
      {
        # Activate the reusable Strix Halo tuning baseline (kernel params + ROCm
        # env) unless opted out. mkDefault so a host can still flip it directly.
        hardware.strix-halo.enable = lib.mkDefault cfg.applyRecommendedSystemSettings;

        # Codifies the blog's manual `mkdir -p` layout. NOTE: the cache dir must
        # live on a real filesystem that supports direct I/O — a tmpfs or the
        # container overlay is refused and the disk cache silently stays
        # memory-only. tmpfiles therefore only creates the mountpoint dir; the
        # real filesystem behind ${cfg.cacheDir} is a host-level concern.
        systemd.tmpfiles.rules = [
          "d ${cfg.modelDir} 0755 root root - -"
          "d ${cfg.cacheDir} 0755 root root - -"
        ]
        # The NPU sidecar expects its converted models under
        # ${modelDir}/npu (the oci runtime mounts that at /models/npu);
        # create it so the tree can be populated without a manual mkdir.
        ++ lib.optionals cfg.npu.enable [
          "d ${cfg.modelDir}/npu 0755 root root - -"
        ];

        # Records the pinned HF revision so the model pull can be validated and
        # reproduced (mirrors the upstream reference example).
        environment.etc."halogen/model-revision".text = "${cfg.modelRevision}\n";
        # Keeps the `hf` downloader available for explicit, revision-pinned
        # re-pulls: hf download peonist-ai/halogen-qwen3.8-flash-next ...
        environment.systemPackages = [ pkgs.python3Packages.huggingface-hub ];

        # Gates the server unit: fails activation early if the pinned model
        # artefacts are missing or truncated (see validateScript above).
        systemd.services.halogen-flash-server-validate = {
          description = "Validate halogen-flash-server model artefacts";
          after = [ "local-fs.target" ];
          wants = [ "local-fs.target" ];
          before = [ serverUnit ];
          requiredBy = [ serverUnit ];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            ExecStart = "${validateScript}";
          };
        };
      }

      # The oci runtime: rootful podman driving the pinned container.
      (lib.mkIf (cfg.runtime == "oci") {
        # Rootful podman is what the oci-containers podman backend drives.
        virtualisation.podman.enable = true;

        virtualisation.oci-containers.backend = "podman";

        virtualisation.oci-containers.containers.halogen-flash-server = {
          # Pin exactly; never :latest.
          # TODO: follow up with a @sha256: digest pin for full supply-chain
          # reproducibility — it would append to the interpolated image below
          # (do not fabricate one — resolve it from the registry).
          image = "ghcr.io/peonist-ai/halogen-flash-server:${cfg.version}";
          # Pulled in by podman.service at boot, so the container survives host
          # reboots — this replaces the blog's manual halogen-stack.service
          # oneshot (plain docker `restart: unless-stopped` did not: the engine
          # exits rc=1 on takedown and docker treats it as stopped).
          autoStart = true;
          podman.sdnotify = "healthy";
          environment = defaultEnvironment // cfg.extraEnvironment;
          volumes = [
            "${cfg.modelDir}:/models:ro"
            "${cfg.cacheDir}:/cache"
          ]
          ++ lib.optionals cfg.npu.enable [ "${xrtSource}:/opt/xilinx/xrt:ro" ];
          devices = [
            "/dev/kfd:/dev/kfd"
            "/dev/dri:/dev/dri"
          ]
          ++ lib.optionals cfg.npu.enable [ "${cfg.npu.device}:/dev/accel/accel0" ];
          # NEVER bind 0.0.0.0 — the API has no auth, so the loopback binding is
          # the access control. Deliberately no firewall rules: nothing should be
          # reachable beyond the loopback interface.
          ports = [
            "${cfg.hostAddress}:${builtins.toString cfg.hostPort}:${builtins.toString cfg.containerPort}"
          ];
          extraOptions = [
            # Lets a container that survived a unit restart be replaced instead
            # of wedging the fixed container name.
            "--replace"
            "--ipc=host"
            # Locked weights; the mmap/lock fails without this.
            "--ulimit"
            "memlock=-1:-1"
            # Matches upstream's every-invocation flag set; ROCm kfd ioctls trip
            # the default seccomp profile.
            "--security-opt"
            "seccomp=unconfined"
            # keep-groups is a Podman keyword: it inherits the host's
            # supplementary groups (video/render) into the container. The
            # numeric GIDs the compose file needed (39/105) were a Docker-only
            # workaround — docker resolves group NAMES against the container's
            # /etc/group, which has neither.
            "--group-add"
            "keep-groups"
            # Readiness ("model is ready") is observed via GET /health; the
            # healthcheck wires podman's sdnotify so the unit reports healthy
            # (faithful to the upstream reference example).
            "--health-cmd=/usr/local/bin/halogen-healthcheck auto"
            "--health-interval=30s"
            "--health-on-failure=kill"
            "--health-retries=3"
            "--health-start-period=45m"
            "--health-timeout=35s"
          ];
        };

        # The podman backend prefixes container units with "podman-".
        systemd.services.podman-halogen-flash-server = {
          # Same artefact list the validate oneshot gates on (existence only;
          # the oneshot adds the non-empty check).
          unitConfig.AssertPathExists = requiredArtefacts;
          unitConfig.RequiresMountsFor = [ cfg.modelDir ];
          serviceConfig = {
            LimitMEMLOCK = "infinity";
            RestartSec = "10s";
            # Compose stop_grace_period: the disk cache writes each turn's rows
            # behind the request, so give shutdown time to flush. mkForce because
            # oci-containers sets TimeoutStopSec = 120 itself.
            TimeoutStopSec = lib.mkForce "60s";
          };
        };
      })

      # The package runtime: the nix-built binary run directly by systemd.
      (lib.mkIf (cfg.runtime == "package") {
        systemd.services.halogen-flash-server = {
          description = "halogen-flash-server inference server";
          after = [ "network.target" ];
          # Without this the unit is only linked into /etc/systemd/system and
          # never pulled in at boot (the oci runtime gets its wantedBy from
          # the oci-containers module's autoStart instead).
          wantedBy = [ "multi-user.target" ];
          # Same artefact list the validate oneshot gates on (existence only;
          # the oneshot adds the non-empty check).
          unitConfig.AssertPathExists = requiredArtefacts;
          unitConfig.RequiresMountsFor = [ cfg.modelDir ];
          serviceConfig = {
            # The wrapper defaults to mode "all" (engine + API).
            ExecStart = "${cfg.package}/bin/halogen-flash-server";
            Environment = lib.mapAttrsToList (k: v: "${k}=${v}") (defaultEnvironment // cfg.extraEnvironment);
            # Locked weights; the mmap/lock fails without this (the 8 MiB
            # systemd default is what forces manual `sudo` runs).
            LimitMEMLOCK = "infinity";
            # The engine exits rc=1 on takedown, so restart unconditionally
            # (plain docker `restart: unless-stopped` treated that as stopped).
            Restart = "always";
            RestartSec = "10s";
            # Compose stop_grace_period: the disk cache writes each turn's rows
            # behind the request, so give shutdown time to flush.
            TimeoutStopSec = "60s";
          };
        };
      })
    ]
  );
}
