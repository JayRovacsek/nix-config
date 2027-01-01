{
  config,
  lib,
  self,
  ...
}:
let
  inherit (self.common.config.services.headscale)
    derpServerStunPort
    grpcPort
    metricsPort
    port
    publicDomain
    subdomain
    ;

  # Use the configured value for ACL generation
  inherit (config.services.headscale.settings.dns) base_domain;
  # Default value from flake common config
  defaultBaseDomain = self.common.config.services.headscale.base_domain;

  # All upstream DNS resolvers blocky manages, consumed verbatim by
  # dns.nameservers.global below (no hard-coded copy). Reached through
  # self.common — pure flake data present in every evaluation, including the
  # VM tests — rather than config.services.blocky.*, so this cannot crash
  # eval on a closure without the blocky NixOS module (the latent trap
  # already noted for the extra_records mkIf further down).
  blocky-nodes = self.common.config.services.blocky.nodes;

  # Each entry maps to a preauth-<name>.age secret. Keys are tagged so
  # their nodes register as tagged devices (headscale 0.28+ requires a key
  # to be user-owned or tagged, never neither).
  preauthKeys = [
    {
      name = "work";
      ephemeral = false;
      inherit (config.age.secrets.preauth-work) path;
    }
    {
      name = "reverse-proxy";
      inherit (config.age.secrets.preauth-reverse-proxy) path;
    }
    {
      name = "nextcloud";
      inherit (config.age.secrets.preauth-nextcloud) path;
    }
    {
      name = "log";
      inherit (config.age.secrets.preauth-log) path;
    }
    {
      name = "general";
      ephemeral = false;
      inherit (config.age.secrets.preauth-general) path;
    }
    {
      name = "game";
      inherit (config.age.secrets.preauth-game) path;
    }
    {
      name = "download";
      inherit (config.age.secrets.preauth-download) path;
    }
    {
      name = "dns";
      inherit (config.age.secrets.preauth-dns) path;
    }
    {
      name = "auth";
      inherit (config.age.secrets.preauth-auth) path;
    }
    {
      name = "admin";
      ephemeral = false;
      inherit (config.age.secrets.preauth-admin) path;
    }
    {
      name = "ai";
      ephemeral = false;
      inherit (config.age.secrets.preauth-ai) path;
    }
  ];

  # Admin devices can reach everything on the tailnet. Since 0.29, "*" as a
  # destination resolves to the Tailscale CGNAT/ULA ranges rather than all
  # IPs, which is exactly the intent here.
  allow-admin-to-all = [
    {
      action = "accept";
      src = [ "tag:admin" ];
      dst = [ "*:*" ];
    }
  ];

  allow-all-to-dns = [
    {
      action = "accept";
      src = [ "*" ];
      dst = [ "tag:dns:53,8053" ];
    }
  ];

  # Devices that registered with the same tagged pre-auth key share that tag
  # and can therefore reach each other. Since headscale 0.28 tags supplant
  # the old namespaces/users grouping: membership in the tag is what enables
  # this intra-group traffic.
  allow-to-self = builtins.map (x: {
    action = "accept";
    src = [ "tag:${x.name}" ];
    dst = [ "tag:${x.name}:*" ];
  }) preauthKeys;

  # Ref: https://tailscale.com/kb/1103/exit-nodes#prerequisites
  allow-all-to-internet-via-exit-node = [
    {
      action = "accept";
      src = [ "*" ];
      dst = [
        "0.0.0.0/0:*"
        "::/0:*"
      ];
    }
  ];

in
{
  imports = [
    ../../options/modules/headscale
  ];

  age.secrets = builtins.foldl' (a: b: a // b) { } (
    builtins.map
      (x: {
        "${lib.strings.removeSuffix ".age" x}" = {
          file = ../../secrets/tailscale/${x};
          mode = "0400";
          owner = config.services.headscale.user;
        };
      })
      (
        builtins.filter (z: (lib.strings.hasSuffix ".age" z)) (
          builtins.attrNames (builtins.readDir ../../secrets/tailscale)
        )
      )
  );

  networking.firewall = {
    # NOTE: grpcPort (50443) is deliberately NOT opened here. headscale binds
    # the gRPC listener to 127.0.0.1 only — upstream offers no TLS for it, and
    # our chosen remote-admin path (headPlane >=0.8.1) drives the HTTP REST
    # endpoint on :8080 exclusively, never gRPC. Opening the port would
    # advertise a closed listener and invite casual exposure of an
    # unencrypted control plane.
    #
    # NOTE: metricsPort (9090) is deliberately NOT opened here either
    # (user-adjudicated): metrics_listen_addr is bound to 127.0.0.1 on
    # purpose, and nothing scrapes headscale metrics cross-machine today —
    # the alloy stack has no headscale job — so an inbound rule would be
    # inert. The trusted-management-CIDR follow-up (common/topology.nix
    # derives per-VLAN cidrv4 values, e.g. headscale VLAN 25 =>
    # 192.168.25.0/24, but nothing consumes them in firewall rules) only
    # becomes relevant IF a remote collector is ever wanted; at that point
    # re-open the binding and add a source-scoped rule (nftables/iptables
    # extraConfig snippet) together, not one without the other.
    allowedTCPPorts = [
      port
    ];
    allowedUDPPorts = [
      port
      derpServerStunPort
    ];
  };

  services.headscale = {
    enable = true;
    inherit port;
    address = "0.0.0.0";

    inherit preauthKeys;

    acl.acls =
      allow-admin-to-all ++ allow-all-to-dns ++ allow-to-self ++ allow-all-to-internet-via-exit-node;

    # This will override settings that are not exposed as nix module options
    settings = {
      derp = {
        server = {
          enabled = true;
          region_id = 999;
          # Derived from the public DNS zone in common config: first label of
          # publicDomain ("rovacsek.com" => "rovacsek").
          region_code = lib.head (lib.splitString "." publicDomain);
          region_name = "stun.${subdomain}.${publicDomain}";
          stun_listen_addr = "0.0.0.0:${builtins.toString derpServerStunPort}";
        };
        auto_update_enabled = true;
        update_frequency = "24h";
      };

      server_url = "https://${subdomain}.${publicDomain}";

      node.ephemeral.inactivity_timeout = "5m";

      dns = {
        base_domain = lib.mkDefault defaultBaseDomain;
        override_local_dns = false;
        magic_dns = true;
        # Global resolvers: every node blocky manages (see blocky-nodes
        # above), replacing the former single hard-coded address.
        nameservers.global = blocky-nodes;
        search_domains = [ base_domain ];

        # Because we utilise blocky locally across all machines but
        # Tailscale will take control of DNS once a client is connected,
        # we'll opt to inject all custom records from blocky into tailscale
        # to ensure continuity in that space.
        # Blocky only supports A and AAAA, but as we don't use ipv6 we can
        # blindly assume A records here for now.
        #
        # There's a future in which we can bootstrap tailscale suitably to
        # simply consume DNS from a suitable node utilising blocky - but it's
        # still a work in progress.
        #
        # NOTE (future, no behaviour change today): if headPlane-managed DNS is
        # ever adopted, records must move to `dns.extra_records_path` (a JSON
        # file headscale watches) — headPlane only writes DNS through that
        # path and treats inline extra_records as read-only.
        extra_records = lib.mkIf config.services.blocky.enable (
          lib.mapAttrsToList (name: value: {
            inherit name value;
            type = "A";
          }) config.services.blocky.settings.customDNS.mapping
        );
      };

      # Bind choices are deliberate — do not flip these open casually:
      # - grpc_listen_addr stays on 127.0.0.1: upstream headscale has no TLS
      #   support for the gRPC listener, so remote gRPC (CLI-over-TCP) is
      #   unsupported/unencrypted; the sanctioned remote-admin path is the REST
      #   API on :8080 (used by headPlane) or the local unix socket.
      # - metrics_listen_addr is on 127.0.0.1 by explicit user adjudication:
      #   nothing scrapes headscale metrics cross-machine today (alloy has no
      #   headscale job), so the endpoint stays loopback-only and the
      #   matching inbound firewall rule was dropped as inert. If a remote
      #   collector is ever wanted, re-open the binding and add a
      #   source-scoped rule (trusted management CIDR) together — see the
      #   notes in networking.firewall above.
      metrics_listen_addr = "127.0.0.1:${builtins.toString metricsPort}";
      grpc_listen_addr = "127.0.0.1:${builtins.toString grpcPort}";
    };
  };
}
