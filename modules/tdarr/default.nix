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
  # The single local node's unit names, spelled to mirror the units upstream
  # generates: tdarr-server, tdarr-node-<id> and tdarr-node-config-<id>. An
  # upstream rename would SILENTLY deactivate the GPU escapes below — eval
  # gates do not flag partial units attached to a service that no longer
  # exists. The localNodeId façade option keeps both modules in lockstep;
  # re-check these spellings against upstream whenever the nixpkgs pin bumps.
  workerNodeUnitNames = lib.optionals isWorker [
    "tdarr-node-${cfg.localNodeId}"
    "tdarr-node-config-${cfg.localNodeId}"
  ];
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
        # Explicit named roots — NOT attrValues: this list IS the full
        # owner-approved scope, resolved solely from the canonical
        # services.media.libraries record. Further libraries join only by
        # explicit amendment of that record (standing owner-approved scope rule).
        # Upstream maps each entry to ReadWritePaths on the generated units.
        libraryDir = [
          mediaLibraries.movies.path
          mediaLibraries.tv.path
        ];
        user = "tdarr"; # matches inventory name; upstream additive merge OK
        group = "media";
        server = lib.mkIf isController {
          enable = true;
          serverPort = inv.port; # API port sourced from the services.tdarr inventory record
          webUIPort = cfg.webuiPort; # façade default <- inventory webui-port
          # server bind address intentionally unset — upstream default binds all interfaces; fleet-relevant addresses live in the inventory record
          # upstream's openFirewall rendering is deliberately disabled: the
          # house-side networking.firewall declaration below owns the inbound
          # ports instead (drift-resistant across nixpkgs bumps; also avoids
          # duplicate port entries from the two lists unioning)
          openFirewall = false;
          cronPluginUpdate = "0 2 * * *"; # carried over from legacy intent
          maxLogSizeMB = 10;
          # LAN-trust at bring-up; whether the UI sits behind Authelia simply
          # follows the inventory record's authelia flag.
          auth.enable = inv.authelia;
          environmentFile = lib.mkIf inv.authelia "/run/agenix/tdarr-server-env";
        };
      };

      # House-owned inbound firewall (jellyfin-façade precedent,
      # options/modules/jellyfin/default.nix:77-84): the controller's API and
      # web UI listeners, sourced from inventory/façade fields per the owner
      # rule — no literal ports here. Gated on isController: client/worker
      # roles only dial out to the server and must never open inbound ports.
      # Supersedes upstream's openFirewall rendering (held false above so the
      # two lists never union into duplicate entries); re-check this coverage
      # whenever the nixpkgs pin bumps, in case upstream gains listeners.
      networking.firewall.allowedTCPPorts = lib.mkIf isController [
        inv.port
        cfg.webuiPort
      ];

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
