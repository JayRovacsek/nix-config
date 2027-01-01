# Declarative management of the halogen-flash-server Qwen-family inference
# server (Strix Halo): "oci" runs the pinned upstream image via
# virtualisation.oci-containers/podman, "package" runs a nix-built binary
# via systemd. Self-sufficient: the oci runtime enables rootful podman.
{
  config,
  lib,
  pkgs,
  self,
  ...
}:
let
  cfg = config.services.halogen-flash-server;

  modelsPrefix = if cfg.runtime == "oci" then "/models" else cfg.modelDir;
  cachePrefix = if cfg.runtime == "oci" then "/cache" else cfg.cacheDir;
  apiPort = if cfg.runtime == "oci" then cfg.containerPort else cfg.hostPort;

  # Store path or host directory feeding XILINX_XRT and the oci ro-mount.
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
    # The KV pool is the memory knob: ~29.5 KiB/position at bf16, so 786,432
    # positions ≈ 22 GiB holds one full-length request (524,288 + 65,536) with
    # spare. Too little headroom starves the n-gram page cache and stalls
    # requests; HALOGEN_KV_POOL_FIT lowers the pool to fit. Hosts may override
    # freely: extraEnvironment merges OVER these defaults (later wins), so
    # nothing here can shadow a host's choice. See KV_POOL_POSITIONS hosts' notes.
    HALOGEN_KV_POOL_POSITIONS = "786432";
    HALOGEN_REASONING_EFFORT = "low"; # unset == the template's xhigh
    HALOGEN_MAX_TOKENS_DEFAULT = "32768"; # budget when a request sends none (hard cap 65536)
    HALOGEN_CACHE_DIR = cachePrefix;
    HALOGEN_CACHE_DISK_GIB = "64";
    HALOGEN_CACHE_PRUNE_OLD = "1"; # else every upgrade leaves a 30-60 GB subtree behind
    # HALOGEN_CHECKPOINT mirrors the validated artefact, so it can never drift
    # from the gated file. Companion drafting heads are auto-discovered beside
    # it and NO flag names them — pull the whole repo, since the companions
    # matter; otherwise 305-510 MB downloads sit idle. On ht5 the block drafter
    # (qwen4-35b-a3b-dflash2-ht5-mixed.hgn) is the DEFAULT since 0.24.0
    # (HALOGEN_DRAFTER=mtp opts back); on ht4 it requires HALOGEN_DRAFTER=block.
    # Absence of a companion degrades gracefully to previous-release speed.
    HALOGEN_CHECKPOINT = "${modelsPrefix}/${cfg.checkpointFile}";
  }
  // lib.optionalAttrs cfg.enableVision {
    # Path form, interpolated so it can never drift from the validated artefact.
    HALOGEN_VISION_TOWER = "${modelsPrefix}/${cfg.visionFile}";
  }
  // lib.optionalAttrs cfg.npu.enable {
    # Entrypoint reads the sidecar list from HALOGEN_NPU_MODELS and locates
    # files under _hg_npu_dir; set explicitly to mirror the tmpfiles tree.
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

  # Validates pinned artefacts before the engine starts: non-empty plus logged sizes.
  requiredArtefacts = [
    "${cfg.modelDir}/${cfg.checkpointFile}"
    "${cfg.modelDir}/${cfg.lookupTableFile}"
  ]
  ++ lib.optionals cfg.enableVision [ "${cfg.modelDir}/${cfg.visionFile}" ];

  # Globs skip the stock repo's superseded/experimental trees; derivatives see modelRepo.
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

  # Unit gated by the validate oneshot, per runtime:
  serverUnit =
    if cfg.runtime == "oci" then
      "podman-halogen-flash-server.service"
    else
      "halogen-flash-server.service";
in
{
  # Imported unconditionally (conditional imports may not reference config); gating happens below.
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

        # The cache dir must live on a real filesystem supporting direct I/O —
        # a tmpfs or container overlay is refused and the disk cache silently
        # stays memory-only; tmpfiles only creates the mountpoint dir.
        systemd.tmpfiles.rules = [
          "d ${cfg.modelDir} 0755 root root - -"
          "d ${cfg.cacheDir} 0755 root root - -"
        ]
        # Create modelDir/npu so the NPU sidecar tree can be populated.
        ++ lib.optionals cfg.npu.enable [
          "d ${cfg.modelDir}/npu 0755 root root - -"
        ];

        # Records the pinned HF revision.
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
          # Survives host reboots; the engine exits rc=1 on takedown, so restart unconditionally.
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
            "--replace"
            "--ipc=host"
            # Locked weights; the mmap/lock fails without this.
            "--ulimit"
            "memlock=-1:-1"
            # Matches upstream's every-invocation flag set; ROCm kfd ioctls trip
            # the default seccomp profile.
            "--security-opt"
            "seccomp=unconfined"
            # inherit host video/render groups into the container
            "--group-add"
            "keep-groups"
            # healthcheck observes GET /health and feeds podman sdnotify.
            "--health-cmd=/usr/local/bin/halogen-healthcheck auto"
            "--health-interval=30s"
            "--health-on-failure=kill"
            "--health-retries=3"
            "--health-start-period=45m"
            "--health-timeout=35s"
          ];
        };

        systemd.services.podman-halogen-flash-server = {
          unitConfig.AssertPathExists = requiredArtefacts;
          unitConfig.RequiresMountsFor = [ cfg.modelDir ];
          serviceConfig = {
            LimitMEMLOCK = "infinity";
            RestartSec = "10s";
            # flush disk-cache rows behind the request; mkForce: oci-containers sets 120.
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
          unitConfig.AssertPathExists = requiredArtefacts;
          unitConfig.RequiresMountsFor = [ cfg.modelDir ];
          serviceConfig = {
            ExecStart = "${cfg.package}/bin/halogen-flash-server";
            Environment = lib.mapAttrsToList (k: v: "${k}=${v}") (defaultEnvironment // cfg.extraEnvironment);
            # Locked weights; the mmap/lock fails without this.
            LimitMEMLOCK = "infinity";
            # Exit code 1 on takedown: restart must be unconditional.
            Restart = "always";
            RestartSec = "10s";
            # flush disk-cache rows behind the request
            TimeoutStopSec = "60s";
          };
        };
      })
    ]
  );
}
