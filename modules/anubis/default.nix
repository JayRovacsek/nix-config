# Anubis anti-bot gateway — natu, single instance.
#
# Topology (owner ruling, December 2026): web -> anubis -> authelia -> endpoint.
# An earlier iteration ran one instance per gated service with each instance's
# TARGET aimed straight at the app, which forced nidorina to perform the
# authelia auth_request BEFORE the proof-of-work hop (web -> authelia ->
# anubis -> endpoint). Collapsing the fleet to a single instance whose TARGET
# is nidorina's internal dispatcher listener inverts that order: Anubis
# challenges first, then the dispatcher re-applies whatever authelia scope
# the inventory declares per virtual host and performs the final proxy hop.
# Anubis itself never learns about Authelia.
#
# The per-service anubisGate.{port,metricsPort} allocations are retired with
# this change; opt-in is now the boolean `anubisGate = true`, and the
# canonical bind/metrics/dispatcher ports live on the services.anubis
# inventory record.
#
# Exposure: the single instance binds strictly to services.anubis.ipv4 (the
# natu container address on the r-proxy fabric), and the firewall below
# admits only the instance/metrics port pair. The r-proxy address is RFC1918
# and unannounced at the edge, so admission here is not world-opening; layer
# CIDR-scoped rich rules should the fabric ever gain a routed external path
# to VLAN 5.
{
  lib,
  self,
  ...
}:
let
  cfg = self.common.config.services;
  anubisCfg = cfg.anubis;
  nginxCfg = cfg.nginx;

  gatedServiceNames = lib.sort (a: b: a < b) (
    lib.attrNames (lib.filterAttrs (_: v: v.anubisGate or false) cfg)
  );
in
{
  # Loudness guarantees in the house style: fail evaluation rather than
  # deploy a silently broken gateway.
  assertions = [
    {
      assertion = builtins.length gatedServiceNames > 0;
      message = "anubis: no services opted in via `anubisGate = true` — check common/config.nix (the single-instance topology would protect nothing).";
    }
    {
      assertion =
        (anubisCfg ? port)
        && (anubisCfg ? metricsPort)
        && (anubisCfg ? dispatcherPort)
        && (anubisCfg.port != anubisCfg.metricsPort);
      message = "anubis: services.anubis must declare distinct `port`, `metricsPort` and `dispatcherPort` fields in common/config.nix.";
    }
    {
      assertion = nginxCfg ? ipv4;
      message = "anubis: the post-challenge dispatcher target derives from services.nginx.ipv4 (nidorina's r-proxy fabric address); that inventory record is missing or lacks `ipv4`.";
    }
    {
      # The retired per-service object shape must not sneak back in.
      assertion = lib.all (name: lib.isBool cfg.${name}.anubisGate) (
        lib.attrNames (lib.filterAttrs (_: v: (v.anubisGate or null) != null) cfg)
      );
      message = "anubis: anubisGate opt-ins must be the boolean `true` — the retired { port, metricsPort } object shape was superseded by the single-instance topology (December 2026).";
    }
  ];

  # Admit only the canonical instance and metrics ports on natu.
  networking.firewall.allowedTCPPorts = [
    anubisCfg.port
    anubisCfg.metricsPort
  ];

  services.anubis.instances.edge = {
    enable = true;
    settings = {
      BIND = "${anubisCfg.ipv4}:${builtins.toString anubisCfg.port}";
      BIND_NETWORK = anubisCfg.bind-network;
      METRICS_BIND = "${anubisCfg.ipv4}:${builtins.toString anubisCfg.metricsPort}";
      METRICS_BIND_NETWORK = anubisCfg.metrics-bind-network;
      # Post-challenge hairpin: everything clearing the proof-of-work is
      # handed to nidorina's internal dispatcher (see hosts/nidorina/nginx.nix),
      # which applies the per-host authelia scope and proxies to the real app.
      TARGET = "${anubisCfg.protocol}://${nginxCfg.ipv4}:${builtins.toString anubisCfg.dispatcherPort}";
    };
    policy = {
      useDefaultBotRules = true;
      settings = {
        logging = {
          format = "text";
          level = "info";
        };
      };
    };
  };
}
