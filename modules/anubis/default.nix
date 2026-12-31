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
#
# Hardening pass (owner-approved balanced package, December 2026): the
# stock policy already DENIES the known AI-agent census (ai-catchall),
# headless browsers and UA-less clients, but plain scripted HTTP clients
# (curl, wget, python-requests, httpx, aiohttp, Go-http-client,
# node-fetch, libwww-perl) match no rule, weigh zero and walk through
# unchallenged — see the community critique archived at
# hackerdude.tech/vault/Anubis/ and lore.kernel.org's "creepy-crawlies"
# measurements, which put the scraper-breaking PoW floor at difficulty 6.
# Countermeasures below: a scripted-client challenge rule, an escalated
# threshold ladder topping out at the memory-hard "slow" algorithm, 72h
# (was 168h) zone-wide cookies — viable only because the topology collapsed
# to one instance — and robots.txt signalling. Java/OkHttp UAs are
# deliberately NOT swept in: Android/Nextcloud mobile clients ride them.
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
      # One proof-of-work per browser zone instead of per host: every gated
      # service shares rovacsek.com (hardcoded fleet-wide, cf. the authelia
      # and nidorina modules). The JWT's X-Real-IP binding keeps stolen
      # cookies inert off-client-IP.
      COOKIE_DOMAIN = "rovacsek.com";
      # Was the 168h upstream default; caps the solve-once-feast-forever
      # window the community analysis flags as Anubis's core economic weakness.
      COOKIE_EXPIRATION_TIME = "72h";
      METRICS_BIND = "${anubisCfg.ipv4}:${builtins.toString anubisCfg.metricsPort}";
      METRICS_BIND_NETWORK = anubisCfg.metrics-bind-network;
      # Serve a robots.txt denying common AI bots by name and everything
      # else by wildcard — appropriate signalling for private infrastructure.
      SERVE_ROBOTS_TXT = true;
      # Post-challenge hairpin: everything clearing the proof-of-work is
      # handed to nidorina's internal dispatcher (see hosts/nidorina/nginx.nix),
      # which applies the per-host authelia scope and proxies to the real app.
      TARGET = "${anubisCfg.protocol}://${nginxCfg.ipv4}:${builtins.toString anubisCfg.dispatcherPort}";
    };
    policy = {
      useDefaultBotRules = true;
      # Scripted HTTP clients that cannot solve a proof-of-work challenge at
      # all. Narrow, high-confidence tokens only (owner ruling: Java/OkHttp
      # stay untouched to protect mobile app clients); appended after the
      # default rules, so already-DENYed agents never reach this.
      #
      # Live-traffic audit (15 d of nginx access logs, 2026-12-31) shows the
      # scripted-UA population is dominated by OWN automation reaching the
      # public vhosts via hairpin (Seerr->Jellyfin, Bazarr, the *arr family,
      # exporters and deploy curls all originate from RFC1918/CGNAT fabric
      # addresses). Hence the paired internal-exemption rule ordered FIRST:
      # same UA tokens, but source-restricted to private ranges, so owned
      # scripts keep walking while identical UAs from foreign sources meet
      # the challenge. Confirmed foreign loud hitters (python-requests from
      # 136.176.238.157 and 103.136.147.206, curl/recon from
      # 103.136.147.171 — owner: "none are likely mine") deliberately fall
      # through to the CHALLENGE rule rather than a DENY, since UA+scope
      # evidence is weaker than the owner-ruling bar for hard blocks.
      extraBots = [
        {
          name = "internal-scripts-exempt";
          user_agent_regex = "(?i:curl|wget|python-requests|python-urllib|httpx|aiohttp|Go-http-client|node-fetch|libwww-perl)";
          remote_addresses = [
            "10.0.0.0/8"
            "172.16.0.0/12"
            "192.168.0.0/16"
            "100.64.0.0/10"
            "::1/128"
            "fc00::/7"
            "fe80::/10"
          ];
          action = "ALLOW";
        }
        {
          name = "scripted-http-clients";
          user_agent_regex = "(?i:curl|wget|python-requests|python-urllib|httpx|aiohttp|Go-http-client|node-fetch|libwww-perl)";
          action = "CHALLENGE";
          challenge = {
            algorithm = "fast";
            difficulty = 6;
          };
        }
      ];
      settings = {
        logging = {
          format = "text";
          level = "info";
        };
        # Full ladder restated: assigning thresholds REPLACES the shipped
        # list (same semantics as the nginx checkConfig skips). Escalations
        # per the hardening note above; tiers 1-2 kept verbatim so genuine
        # browsers stay frictionless.
        thresholds = [
          {
            name = "minimal-suspicion";
            expression = "weight <= 0";
            action = "ALLOW";
          }
          {
            name = "mild-suspicion";
            expression = {
              all = [
                "weight > 0"
                "weight < 10"
              ];
            };
            action = "CHALLENGE";
            challenge = {
              algorithm = "metarefresh";
              difficulty = 1;
            };
          }
          {
            name = "moderate-suspicion";
            expression = {
              all = [
                "weight >= 10"
                "weight < 20"
              ];
            };
            action = "CHALLENGE";
            challenge = {
              algorithm = "fast";
              difficulty = 4; # was 2
            };
          }
          {
            name = "mild-proof-of-work";
            expression = {
              all = [
                "weight >= 20"
                "weight < 30"
              ];
            };
            action = "CHALLENGE";
            challenge = {
              algorithm = "fast";
              difficulty = 6; # was 4; measured scraper-breaking floor
            };
          }
          {
            name = "extreme-suspicion";
            expression = "weight >= 30";
            action = "CHALLENGE";
            challenge = {
              # Memory-hard puzzle: the GPU-trivial fast PoW no longer
              # suffices at the top of the ladder (was fast d6).
              algorithm = "slow";
              difficulty = 6;
            };
          }
        ];
      };
    };
  };
}
