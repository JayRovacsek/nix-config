# Anubis anti-bot gateway fleet — natu.
#
# Provenance: resurrects and generalises the module removed in 6c6435d1
# ("remove hydra jobs, spec generation, and orphaned hydra/anubis modules").
# The original instantiation was hardcoded against a single service (hydra)
# reading common.config.services.{anubis,hydra}; this version is driven
# entirely by the central inventory so any service opting in with
# `anubisGate = { port = N; metricsPort = M; }` gains its own challenging
# proxy instance on natu automatically.
#
# Topology (per upstream docs, docs/admin/installation.mdx): one Anubis
# instance per protected service, sitting between the reverse proxy
# (nidorina) and the target. Anubis averages well under 32 MB RSS, so the
# per-service cluster comfortably fits natu's 1 GB / 100% container cap.
#
# Exposure: instances bind strictly to services.anubis.ipv4 (the natu
# container address on the r-proxy fabric), and the firewall below admits
# only the allocated instance/metrics port pairs. The r-proxy address is
# RFC1918 and unannounced at the edge, so admission here is not
# world-opening; layer CIDR-scoped rich rules should the fabric ever gain
# a routed external path to VLAN 5.
{
  lib,
  self,
  ...
}:
let
  cfg = self.common.config.services;
  anubisCfg = cfg.anubis;

  gatedServiceNames = lib.sort (a: b: a < b) (
    lib.attrNames (
      lib.filterAttrs (
        _: v:
        let
          g = v.anubisGate or { };
        in
        lib.isAttrs g && g ? port && g ? metricsPort
      ) cfg
    )
  );

  instances = lib.listToAttrs (
    map (
      serviceName:
      let
        gate = cfg.${serviceName}.anubisGate;
        target = cfg.${serviceName};
      in
      {
        name = serviceName;
        value = {
          enable = true;
          settings = {
            BIND = "${anubisCfg.ipv4}:${builtins.toString gate.port}";
            BIND_NETWORK = anubisCfg.bind-network;
            METRICS_BIND = "${anubisCfg.ipv4}:${builtins.toString gate.metricsPort}";
            METRICS_BIND_NETWORK = anubisCfg.metrics-bind-network;
            TARGET = "${target.protocol}://${target.ipv4}:${builtins.toString target.port}";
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
    ) gatedServiceNames
  );

  allocatedPorts = lib.flatten (
    map (
      serviceName:
      let
        gate = cfg.${serviceName}.anubisGate;
      in
      [
        gate.port
        gate.metricsPort
      ]
    ) gatedServiceNames
  );
in
{
  # Loudness guarantee mirroring dragonite's guest-contract assertions: two
  # gated services sharing a port would silently collide on natu, so fail
  # evaluation rather than deploy a broken instance map.
  assertions = [
    {
      assertion = (lib.length allocatedPorts) == (lib.length (lib.unique allocatedPorts));
      message = "anubis: duplicate port allocation across gated services — check services.*.anubisGate.{port,metricsPort} in common/config.nix (collision detected over: ${
        builtins.toJSON (
          lib.genList (i: toString (lib.elemAt allocatedPorts i)) (lib.length allocatedPorts)
        )
      }).";
    }
    {
      # Loudness guard for partial opt-ins: the instance factory silently
      # skips gates lacking either field, so a typo'd anubisGate would leave
      # a service quietly ungated. Fail evaluation instead.
      assertion = lib.all (
        name:
        let
          g = cfg.${name}.anubisGate;
        in
        g == { } || (lib.isAttrs g && g ? port && g ? metricsPort)
      ) (lib.attrNames (lib.filterAttrs (_: v: (v.anubisGate or { }) != { }) cfg));
      message = "anubis: malformed anubisGate opt-in detected — every gate object must declare BOTH `port` and `metricsPort` (partial declarations would be silently skipped by the instance factory). Audit services.*.anubisGate in common/config.nix.";
    }
  ];

  # Admit only the allocated instance and metrics ports on natu — the very
  # same allocation feeding the instance map, so divergence is structurally
  # impossible.
  networking.firewall.allowedTCPPorts = allocatedPorts;

  services.anubis.instances = instances;
}
