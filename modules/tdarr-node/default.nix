{
  config,
  lib,
  pkgs,
  self,
  ...
}:
let
  cfg = config.services.tdarr;
  inv = self.common.config.services.tdarr;
  mediaLibraries = self.common.config.services.media.libraries;
  isWorker = cfg.role == "client" || cfg.role == "both";
  gpuCapable = pkgs.config.cudaSupport or false;
  useGpu = cfg.workerPreset == "gpu" || (cfg.workerPreset == "auto" && gpuCapable);

  # Inventory-derived default; explicit façade override wins. The façade's
  # format assertion guarantees any override matches scheme://host:port, so
  # the match below cannot silently yield null on misconfigured input — it
  # validates FORMAT only, not full URI validation: userinfo@, trailing
  # slashes and IPv6 literals are neither accepted nor meaningfully supported
  # (LAN-fleet scale).
  serverUrl =
    if cfg.serverUrl != null then
      cfg.serverUrl
    else
      "${inv.protocol}://${inv.ipv4}:${toString inv.port}";
  urlParts = builtins.match "[a-z]+://([^:/]+):([0-9]+)" serverUrl;
  serverIp = builtins.head urlParts;
  serverPort = lib.toInt (builtins.elemAt urlParts 1);

  # Preset intent: the GPU arrangement pins a single hardware encoder lane
  # (transcodeGPU = 1) and zeroes CPU transcoding so health checks retain
  # spare cores; the CPU arrangement spreads load across two software lanes
  # (transcodeCPU = 2) with a reduced health-check footprint.
  workers =
    if useGpu then
      {
        transcodeGPU = 1;
        transcodeCPU = 0;
        healthcheckGPU = 1;
        healthcheckCPU = 1;
      }
    else
      {
        transcodeGPU = 0;
        transcodeCPU = 2;
        healthcheckGPU = 0;
        healthcheckCPU = 1;
      };
in
{
  # Ride-along façade import keeps this module STANDALONE: a bare-metal worker
  # (future missingno) imports ONLY modules/tdarr-node, so the bespoke options
  # it consumes must be declared in its own closure. NixOS de-duplicates
  # identical import paths, so the controller module loading the same façade
  # alongside this one is harmless (same explicit-import pattern the jellyfin
  # capability module uses).
  # Flake-local coupling: this module assumes the flake-local inventory
  # singleton — every host evaluated through this flake resolves the same
  # services.tdarr record (common/config.nix), so a remote bare-metal worker's
  # derived default dials the single fleet controller. Extraction elsewhere
  # fails unhelpfully (attribute 'common' missing), leaving room for exactly
  # one controller per flake with no per-host serverUrl overrides.
  imports = [ ../../options/modules/tdarr ];

  # Outer gate is plain `isWorker`: the role enum expresses intent, and this
  # block sets nodes.<id>.enable = true itself, activating the upstream node
  # units — no reliance on services.tdarr.enable, which a pure-client host
  # never sets (an enable-conjunction could deadlock activation).
  config = lib.mkIf isWorker {
    # mkDefault base assignments: modules/tdarr sets the SAME scalars plainly
    # on colocated hosts. libraryDir is a listOf — equal-priority definitions
    # would CONCATENATE into duplicate paths — so the worker's copies yield to
    # the controller's plain assignments via mkDefault, while a standalone
    # worker (sole definition present) still resolves working defaults. Keep
    # the values in sync with modules/tdarr if either changes.
    services.tdarr = {
      user = lib.mkDefault "tdarr";
      group = lib.mkDefault inv.users.tdarr.group;
      dataDir = lib.mkDefault "/var/lib/tdarr";
      # The owner-approved media-library scope, resolved through explicit
      # named references (NOT attrValues) to the canonical
      # services.media.libraries record, so the controller and worker lists
      # cannot drift apart. Further roots join only by explicit amendment of
      # that record (standing owner-approved scope rule). Upstream converts each
      # entry into the node unit's ReadWritePaths, so listing exactly these
      # mounted roots keeps the sandbox narrow while letting the worker
      # transcode in place. Same-mount deployments can therefore share one
      # inventory record.
      libraryDir = lib.mkDefault [
        mediaLibraries.movies.path
        mediaLibraries.tv.path
      ];
    };

    # Collocated/identical-mount deployments need NO pathTranslators: server
    # and node see the same canonical roots recorded in
    # services.media.libraries (upstream docs guidance). A remote mapped
    # worker behind NFS would instead need translation pairs mapping each
    # server-side canonical library path (services.media.libraries.<name>.path)
    # to the node's remote mount placeholder — noted, not built.

    services.tdarr.nodes.${cfg.localNodeId} = {
      enable = true;
      # display name defaults upstream to "<hostname>-<nodeId>" (e.g. weezing-local)
      serverURL = serverUrl;
      serverIP = serverIp; # must match serverURL host — the node
      inherit serverPort; # binary uses these for internal API calls
      type = "mapped";
      priority = 0;
      pollInterval = 2000;
      maxLogSizeMB = 10;
      cronPluginUpdate = "0 2 * * *";
      inherit workers;
      environmentFile = lib.mkIf inv.authelia "/run/agenix/tdarr-node-env";
    };
  };
}
