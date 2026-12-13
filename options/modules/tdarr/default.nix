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
in
{
  options.services.tdarr = {
    role = lib.mkOption {
      type = lib.types.enum [
        "controller"
        "client"
        "both"
      ];
      default = "both";
      description = ''
        Composition of this host: whether it runs the Tdarr server
        (controller), a processing node (client), or both. Colocated
        deployments keep "both".
      '';
    };

    webuiPort = lib.mkOption {
      type = lib.types.port;
      default = inv.webui-port;
      defaultText = lib.literalExpression "self.common.config.services.tdarr.webui-port";
      description = "Port the Tdarr web UI listens on (distinct from the inventory serverPort 8266 used by node dial-ins).";
    };

    workerPreset = lib.mkOption {
      type = lib.types.enum [
        "auto"
        "gpu"
        "cpu"
      ];
      default = "auto";
      description = ''
        Worker-count preset for local nodes. "auto" selects GPU workers when
        the host evaluates with cudaSupport (dragonite-family guests), CPU
        workers otherwise. Counts remain overridable per node via upstream
        services.tdarr.nodes.<id>.workers.
      '';
    };

    serverUrl = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = ''
        Override for the controller URL local nodes dial into. Null (default)
        derives http://<services.tdarr.ipv4>:<serverPort> from inventory —
        correct for collocated "both" hosts and for guests sharing one
        inventory record. Pure-client hosts belonging to a REMOTE controller
        must set this explicitly (see assertion).
      '';
      # Documentation-range placeholder (RFC 5737) standing in for a REMOTE
      # controller URL; substitute the real host:port in situ.
      example = "http://203.0.113.10:8266";
    };

    localNodeId = lib.mkOption {
      type = lib.types.str;
      default = "local";
      description = ''
        Identifier of the single local worker node this repo convention creates.
        Shared between modules/tdarr (GPU-escape unit naming) and
        modules/tdarr-node (the nodes.<id> attribute) so the two halves can
        never silently drift apart.
      '';
    };

    av1 = {
      policyFile = lib.mkOption {
        type = lib.types.path;
        default = ../../../modules/tdarr/flows/av1-policy.json;
        defaultText = lib.literalExpression "../../../modules/tdarr/flows/av1-policy.json";
        description = "Policy constants seeded into the server data directory (copy-if-absent).";
      };
    };
  };

  config =
    lib.mkIf (pkgs.stdenv.hostPlatform.isLinux && (cfg.enable || cfg.server.enable || cfg.nodes != { }))
      {
        assertions = [
          {
            assertion = cfg.role != "client" || cfg.serverUrl != null || cfg.server.enable;
            message = ''
              services.tdarr.role = "client" needs an explicit services.tdarr.serverUrl
              (scheme://host:port) or a locally enabled server.
            '';
          }
          {
            assertion = cfg.serverUrl == null || builtins.match "[a-z]+://[^:/]+:[0-9]+" cfg.serverUrl != null;
            message = ''
              services.tdarr.serverUrl override must look like http://host:port — the
              port is required because it seeds the node's serverIP/serverPort fields.
            '';
          }
        ];
      };
}
