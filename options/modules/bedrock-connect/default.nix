{
  config,
  lib,
  pkgs,
  self,
  ...
}:
let
  inherit (pkgs.stdenv.hostPlatform) system;

  server = {
    options = {
      name = lib.mkOption {
        description = "Name of the server";
        type = lib.types.str;
      };

      iconUrl = lib.mkOption {
        description = "URL of an image displayed beside the server in the server list";
        type = lib.types.str;
      };

      address = lib.mkOption {
        description = "Hostname or IPv4 address of the server";
        type = lib.types.str;
      };

      port = lib.mkOption {
        description = "Port the target server listens on";
        type = lib.types.port;
      };
    };
  };

  cfg = config.services.bedrock-connect;

  # BedrockConnect's own loader resolves net_mode case-insensitively;
  # mirror that so the both-mode assertion below matches whichever
  # spelling of BC_NET_MODE reaches the unit. Falls back to the upstream
  # default ("nethernet") when unset.
  netMode =
    let
      matching = builtins.filter (name: lib.toLower name == "bc_net_mode") (
        builtins.attrNames cfg.environment
      );
    in
    if matching == [ ] then "nethernet" else cfg.environment.${builtins.head matching};

  # Environment keys the unit synthesises from the dedicated options; an
  # overlay rewriting them desyncs the listener from the firewall. The
  # failure direction is restriction (unlisted listeners get dropped,
  # never opened), but the configuration is still wrong, so ban them.
  reservedEnvOffenders =
    let
      reserved = [
        "bc_port"
        "bc_webrtc_port"
        "bc_custom_servers"
      ];
    in
    builtins.filter (name: builtins.elem (lib.toLower name) reserved) (
      builtins.attrNames cfg.environment
    );
in
{
  options.services.bedrock-connect = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "If enabled, start a Bedrock Connect Server";
    };

    dataDir = lib.mkOption {
      type = lib.types.path;
      default = "/var/lib/bedrock-connect";
      description = ''
        Directory to store state/data files.
      '';
    };

    servers = lib.mkOption {
      description = ''
        Servers advertised to joining clients. Entries accept either a
        flat { name, iconUrl, address, port } record or a group record
        carrying a content list of those, matching BedrockConnect's
        custom-server JSON schema.
      '';
      type = lib.types.listOf (lib.types.submodule server);
      default = [ ];
    };

    # Overlay for the BedrockConnect environment. Keys map to the upstream
    # loader's schema (any bc_-prefixed variable, lowercased and
    # prefix-stripped; see BedrockConnect.java in upstream 1.73.0). The
    # module synthesises the full baseline — including BC_PORT,
    # BC_WEBRTC_PORT and BC_CUSTOM_SERVERS — at service definition time;
    # definitions here replace individual keys, never the whole contract
    # (an attrsOf default is swapped out wholesale by any host-side
    # definition, which is why this stays empty). Prefer the dedicated
    # options (port, webrtcPort, servers) over raw BC_* keys: only those
    # keep the firewall rules and the listener in lockstep.
    environment = lib.mkOption {
      description = ''
        Per-key overlay applied on top of the module-managed BedrockConnect
        baseline environment. Overlay entries replace individual baseline
        keys; they can never remove one.
      '';
      type = with lib.types; attrsOf str;
      default = { };
    };

    package = lib.mkOption {
      description = "The bedrock-connect package providing the bedrock-connect executable.";
      type = lib.types.package;
      default = self.packages.${system}.bedrock-connect;
    };

    port = lib.mkOption {
      description = ''
        Primary port. Under the default NetherNet transport this carries
        both the HTTP signalling listener (TCP) and, while
        webrtcPort equals it, the ICE listener (UDP).
      '';
      type = lib.types.port;
      default = 19132;
    };

    webrtcPort = lib.mkOption {
      description = ''
        Separate port for the NetherNet ICE (UDP) side. Defaults to
        `port` so the module-managed firewall rules cover every listener;
        only diverge it to unlock net_mode "both", where upstream refuses
        to start on a collision.
      '';
      type = lib.types.port;
      default = cfg.port;
    };

    openFirewall = lib.mkOption {
      description = ''
        Whether the firewall admits inbound traffic for the service: TCP
        on `port` (NetherNet HTTP signalling) plus UDP on `port` and, when
        it differs, on `webrtcPort` (ICE / RakNet). Outbound rules are
        unaffected either way.
      '';
      type = lib.types.bool;
      default = true;
    };

    user = lib.mkOption {
      description = "System user account the service runs as.";
      type = lib.types.str;
      default = "bedrock-connect";
    };

    group = lib.mkOption {
      description = "Primary group of the service user.";
      type = lib.types.str;
      default = cfg.user;
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = lib.toLower netMode != "both" || cfg.webrtcPort != cfg.port;
        message = ''
          services.bedrock-connect: BedrockConnect refuses to start in
          net_mode "both" when the RakNet UDP port and the NetherNet ICE
          UDP port collide (port ${toString cfg.port}); set webrtcPort to a
          distinct value to run both transports.
        '';
      }
      {
        assertion = reservedEnvOffenders == [ ];
        message = ''
          services.bedrock-connect.environment sets reserved key(s)
          ${lib.concatStringsSep ", " reservedEnvOffenders}; drive these
          through the dedicated port/webrtcPort/servers options instead so
          the unit environment, listener and firewall stay in lockstep.
        '';
      }
    ];

    networking.firewall.allowedUDPPorts = lib.mkIf cfg.openFirewall (
      [ cfg.port ] ++ lib.optionals (cfg.webrtcPort != cfg.port) [ cfg.webrtcPort ]
    );

    # NetherNet-mode clients additionally need TCP reachability on the
    # signalling port alongside UDP (per upstream and GeyserMC-aligned
    # guidance). Permitting it here only relaxes this host's inbound
    # firewall — NixOS allows outgoing traffic by default, so any
    # router/gateway port-forwarding must be arranged externally.
    networking.firewall.allowedTCPPorts = lib.mkIf cfg.openFirewall [ cfg.port ];

    systemd.services.bedrock-connect-server = {
      description = "Bedrock Connect Server Service";
      wantedBy = [ "multi-user.target" ];
      after = [ "network.target" ];

      # Baseline first, host overlay last: the overlay replaces individual
      # keys only, so partial tweaks can never strip the port binding, the
      # custom-servers file or the NetherNet lockstep away (see the
      # environment option's rationale).
      environment = {
        BC_DB_TYPE = "none";
        BC_SERVER_LIMIT = "3";
        BC_PORT = builtins.toString cfg.port;
        # Keeps the NetherNet ICE UDP side locked to the signalling TCP
        # port; upstream hardcodes 19132 here, which silently strands
        # the UDP listener on a port openFirewall knows nothing about.
        BC_WEBRTC_PORT = builtins.toString cfg.webrtcPort;
        BC_BINDIP = "0.0.0.0";
        BC_KICK_INACTIVE = "true";
        BC_CUSTOM_SERVERS = builtins.toFile "servers.json" (builtins.toJSON cfg.servers);
        BC_USER_SERVERS = "false";
        BC_FEATURED_SERVERS = "false";
        BC_FETCH_IPS = "true";
        BC_STORE_DISPLAY_NAMES = "true";
        BC_PACKET_LIMIT = "200";
        BC_GLOBAL_PACKET_LIMIT = "100000";
      }
      // cfg.environment;

      serviceConfig = {
        ExecStart = [
          "${lib.getExe cfg.package}"
        ];
        Restart = "always";
        User = cfg.user;
        WorkingDirectory = cfg.dataDir;
      };
    };

    users = {
      groups.${cfg.group} = { };
      users.${cfg.user} = {
        inherit (cfg) group;
        description = "Bedrock Connect service user";
        isSystemUser = true;
        home = cfg.dataDir;
        createHome = true;
      };
    };
  };
}
