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
  isController = cfg.role == "controller" || cfg.role == "both";
  isWorker = cfg.role == "client" || cfg.role == "both";
  gpuEscapesNeeded = (pkgs.config.cudaSupport or false) && config.boot.isContainer;

  # Locally derived unit list — deliberately NOT read from config.systemd.services:
  # forcing that fixed point from inside this module's own let bindings is
  # non-productive (the key set would depend on the assignment that depends on it)
  # and evaluates to infinite recursion. Static derivation from role flags is
  # provably cycle-free; the localNodeId façade option keeps these names in
  # lockstep with modules/tdarr-node. Gating on isController/isWorker prevents
  # orphan partial-unit definitions when a role does not create that unit.
  workerNodeUnitNames = lib.optionals isWorker (
    lib.flatten (
      map (id: [
        "tdarr-node-${id}"
        "tdarr-node-config-${id}"
      ]) [ cfg.localNodeId ]
    )
  );
  escapedUnitNames = lib.optionals isController [ "tdarr-server" ] ++ workerNodeUnitNames;
in
{
  imports = [
    ../../options/modules/tdarr
    self.nixosModules.tdarr-node
  ];

  config = lib.mkMerge [
    (lib.mkIf (isController || cfg.nodes != { }) {
      services.tdarr = {
        enable = isController; # convenience switch: server + auto user plumbing
        package = pkgs.tdarr;
        dataDir = "/var/lib/tdarr"; # survives guest reboots via the weezing /var/lib/tdarr share (real bind mount)
        libraryDir = [
          "/srv/movies"
          "/srv/tv"
        ]; # owner-approved library roots from the controller inventory; upstream maps these to ReadWritePaths on the generated units
        user = "tdarr"; # matches inventory name; upstream additive merge OK
        group = "media";
        server = lib.mkIf isController {
          enable = true;
          serverPort = inv.port; # 8266 from inventory
          webUIPort = cfg.webuiPort; # façade default <- inventory webui-port
          serverIP = "0.0.0.0";
          openFirewall = true;
          cronPluginUpdate = "0 2 * * *"; # carried over from legacy intent
          maxLogSizeMB = 10;
          auth.enable = inv.authelia; # LAN-trust at bring-up; whether the UI sits behind Authelia flows from the inventory record (the plan's auth-enablement precondition governs flipping it)
          environmentFile = lib.mkIf inv.authelia "/run/agenix/tdarr-server-env";
        };
      };

      # Seed AV1 policy assets: plain C copies from the store only when the
      # path is absent, so operator edits survive rebuilds. Column shape mirrors
      # the machine-id precedent verbatim — "C <path> <mode> <user> <group> - - <src>"
      # (two hyphens: age, expiration) at hosts/dragonite/containers.nix:89.
      # Miscounted columns fail SILENTLY at runtime; the guest-assembly gate
      # inspects the rendered rules and the fleet runbook verifies the file on
      # first boot.
      systemd.tmpfiles.rules = lib.mkIf isController [
        "d /var/lib/tdarr/flows 0750 tdarr media - -"
        "C /var/lib/tdarr/flows/av1-policy.json 0644 tdarr media - - ${cfg.av1.policyFile}"
      ];
    })
    (lib.mkIf gpuEscapesNeeded {
      # Escapes precedent: modules/jellyfin/default.nix:12-31 (gated so native or
      # CPU-only hosts keep upstream sandbox defaults).
      systemd.services = lib.genAttrs escapedUnitNames (_unitName: {
        environment.LD_LIBRARY_PATH = "/run/opengl-driver/lib";
        serviceConfig.DeviceAllow = lib.mkForce [
          "/dev/nvidia0 rw"
          "/dev/nvidiactl rw"
          "/dev/nvidia-uvm rw"
          "/dev/nvidia-uvm-tools rw"
          "/dev/nvidia-modeset rw"
        ];
        serviceConfig.PrivateDevices = lib.mkForce false;
      });
    })
  ];
}
