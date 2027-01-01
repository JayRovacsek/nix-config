# Bundled Wazuh server for the snorlax microvm guest: manager + API
# (services.wazuh-server), indexer (services.wazuh-indexer) and dashboard
# (services.wazuh-dashboard), all from the pinned wazuh-nixos flake input.
# One host, three imports — the upstream splits the roles so distributions
# can shard them; the point of this guest is that it does NOT shard them.
#
# Wiring discipline: every port/address comes from the canonical identity
# record at common/config.nix services.wazuh via ./options glue
# (options/modules/wazuh) — no literals on the service path. Certificate,
# key and password FILE PATHS below quote the upstream
# examples/server-parity.nix convention (/run/keys/…): they are plain STRINGS
# resolved at activation, never Nix path literals (a literal would copy
# secret-adjacent bytes into the world-readable store).
#
# CACHE POSTURE — OWNER DECISION (2026-12-31, superseding an earlier
# don't-trust ruling from the same day): the upstream Cachix cache
# (wazuh.cachix.org; upstream README "Use the binary cache") IS trusted —
# flake.nix declares it in nixConfig (CLI side) and modules/nix carries the
# pair daemon-side (host builds substitute instead of compiling). Two
# alignment prerequisites make cache hits STRUCTURAL rather than hopeful:
#   1. the explicit package pinning below: every component takes
#      self.inputs.wazuh.packages.<system>.* directly, so the closures are
#      evaluated in the INPUT's own environment and the microvm adapter's
#      forced cudaSupport/allowUnfree config on the guest nixpkgs
#      instantiation cannot perturb their derivation paths;
#   2. the wazuh-nixpkgs frozen-rev follows in flake.nix: the input
#      evaluates against the EXACT nixpkgs rev its own flake.lock pins (the
#      environment upstream CI built with). Verified 2026-12-31: without
#      the pin, Lix resolved wazuh's nixpkgs to the live nixos-unstable tip
#      rather than the subflake's locked rev — explicit pinning is the only
#      structurally sound alignment.
# MAINTENANCE RULE: bumping the wazuh input requires moving wazuh-nixpkgs to
# the new revision's flake.lock nixpkgs rev, or the cache silently stops
# hitting and source builds resume.
# VERIFIED: the authoring sandbox's egress proxy blocked *.cachix.org, but
# the owner's connected host probed all five closures against
# https://wazuh.cachix.org on 2026-12-31 and CONFIRMED HITS (mechanism:
# nix path-info --store <url> <outPath> with the key above — bounded, never
# builds). Re-probe after any wazuh input bump: a MISS there means the
# frozen rev no longer matches the environment upstream CI built with.
#
# PROVISIONING STATUS — IMPORT DECISIONS ARE OPT-IN (hosts/snorlax only), AND
# FIRST REAL BOOT ON DRAGONITE HAS AN EXPLICIT FOLLOW-UP CHECKLIST:
#   1. key material: /run/keys/* above must ARRIVE PER BOOT (the guest root
#      is ephemeral tmpfs) — agenix identities or the share-seeded contract
#      path must supply every file before the wazuh units start;
#   2. PKI: placeholder distinguished names (options/modules/wazuh) need real
#      certificate subjects; services.wazuh-server.api.tls is left unset, so
#      wazuh-apid SELF-SIGNS — either issue an api cert whose SAN matches
#      services.wazuh.ipv4, or set the dashboard managers[].ca entry below's
#      trust anchor, else dashboard↔API verification fails day two;
#   3. MANAGER STATE PERSISTS TOO (owner decision, sibling layout): the
#      upstream setup script's copy-if-absent semantics leave the mounted
#      /var/ossec contents alone across activations — enrolment keys
#      (client.keys), queues, backups and stats SURVIVE reboots, and even
#      the self-signed sslmanager pair persists once issued (regeneration is
#      conditional on absence). What still resets each boot is package-derived
#      only: regenerated ossec.conf/api.yaml, the credentials keystore and
#      the store-linked framework trees. NOTE the virtiofs uid caveat: the
#      guest's wazuh/wazuh-indexer accounts chown/chmod the mounted trees in
#      NUMERIC uids that bear no relation to host accounts — the host-side
#      seam creates both directories uid-passthrough-safe (1777) and the
#      first-switch boot test (item 4) must confirm the setup script's
#      chowns succeed over the share before trusting the layout.
#   4. BOOT TEST: verify BOTH persistence binds empirically on first switch
#      (findmnt -T /var/lib/wazuh-indexer, findmnt -T /var/ossec, systemctl
#      status of the generated mount units, confirm the virtiofs /srv/logs
#      share underneath), with the host-side directory seam at
#      hosts/dragonite's tmpfiles rules.
{
  config,
  lib,
  pkgs,
  self,
  ...
}:
let
  # Canonical identity record (shared inventory).
  inv = self.common.config.services.wazuh;
  cfg = config.services.wazuh;
  system = pkgs.stdenv.hostPlatform.system;

  # Indexer connection endpoints shared by the manager's indexer connector /
  # filebeat and the dashboard's indexer client. The indexer binds loopback +
  # the NixOS hostname loopback by default (its listenAddress option), so an
  # all-in-one guest talks to it over 127.0.0.1 — no LAN exposure needed.
  indexerUrls = [ "https://127.0.0.1:${toString inv.indexerPort}" ];

  # Progressive parent directories of a path, shortest first ("/srv/logs/
  # wazuh-ossec" -> "/srv/logs"); the persistence assertion below checks the
  # source directories actually lie under a declared share.
  ancestors-of =
    p:
    let
      segments = lib.filter (s: s != "") (lib.splitString "/" p);
    in
    builtins.genList (n: "/${builtins.concatStringsSep "/" (lib.take n segments)}") (
      builtins.length segments
    );

  # Guest inventory entry. NON-FLEET HONESTY: an absent entry yields empty
  # shares, and the coverage assertion BELOW THEN FAILS EVAL LOUDLY (it does
  # not silently degrade — a guest importing this module outside the fleet is
  # a misconfiguration to surface, not paper over); the fallback exists only
  # so option evaluation itself never crashes before the assertions run.
  entry = self.common.config.hosts.${config.networking.hostName} or { };
  guestEntryPresent = entry != { };
  shareHostPaths = map (s: s.hostPath) (entry.shares or [ ]);
in
{
  imports = [
    self.inputs.wazuh.nixosModules.wazuh-dashboard
    self.inputs.wazuh.nixosModules.wazuh-indexer
    self.inputs.wazuh.nixosModules.wazuh-server
    ../../options/modules/wazuh
  ];

  config = {
    services = {
      wazuh-server = {
        enable = true;

        # The upstream package options use mkPackageOption (whose default
        # probes the CONSUMER's pkgs for a wazuh-server attribute, which only
        # the upstream overlay provides), and the flake's own wazuhModule
        # wraps this module with `services.wazuh-server.package = mkDefault
        # (…)`. mkDefault LOWERS definition strength so overrides are easy —
        # so pin the flake's per-system packages with a PLAIN assignment
        # (equal priorities would collide at merge; plain outranks the
        # default-strength pin) and the nested guest instantiation evaluates
        # stand-alone.
        package = self.inputs.wazuh.packages.${system}.wazuh-server;

        # Dedicated guest on the log VLAN: the agent/enrollment/API listeners
        # exist to be reached (fleet agents cross into this segment by design).
        openFirewall = true;

        remote.port = inv.agentPort;
        auth.port = inv.enrollmentPort;
        api.port = inv.apiPort;

        # null disables the indexer block, vulnerability detection and filebeat
        # alert shipping (see the upstream option description) — wired, because
        # the bundle includes the indexer below.
        indexer = {
          hosts = indexerUrls;
          tls = {
            ca = "/run/keys/wazuh-indexer-root-ca.pem";
            certificate = "/run/keys/wazuh-indexer-filebeat.pem";
            key = "/run/keys/wazuh-indexer-filebeat-key.pem";
          };
          usernameFile = "/run/keys/wazuh-indexer-username";
          passwordFile = "/run/keys/wazuh-indexer-password";
        };
      };

      wazuh-indexer = {
        enable = true;

        # Explicit cache-aligned pin (same rationale as the wazuh-server and
        # wazuh-dashboard packages above): take the closure from the INPUT's
        # own evaluation environment rather than the module's option default
        # (which routes through the consumer's pkgs instantiation).
        package = self.inputs.wazuh.packages.${system}.wazuh-indexer;

        # Heap stays at the upstream 1g default until MEASURED telemetry from
        # the guest says otherwise (bring-up discipline: no guessed tuning).
        nodeDistinguishedNames = cfg.indexerDistinguishedNames;
        tls = {
          ca = "/run/keys/wazuh-indexer-root-ca.pem";
          certificate = "/run/keys/wazuh-indexer-node.crt";
          key = "/run/keys/wazuh-indexer-node.key";
        };
        admin = {
          certificate = "/run/keys/wazuh-indexer-admin.crt";
          key = "/run/keys/wazuh-indexer-admin.key";
          distinguishedNames = cfg.indexerAdminDistinguishedNames;
        };
        users = {
          # The upstream module asserts explicit users — demo passwords are
          # never installed. One administrative internal user suffices for the
          # bundle; the deployment follow-up provisions its bcrypt hash file.
          admin = {
            passwordHashFile = "/run/keys/wazuh-indexer-admin-password-hash";
          };
        };
      };

      wazuh-dashboard = {
        enable = true;
        # Same plain-pinning rationale as wazuh-server above (the raw
        # dashboard module only carries an option-level default, so the plain
        # pin is unambiguous).
        package = self.inputs.wazuh.packages.${system}.wazuh-dashboard;

        # The canonical web entry recorded site-wide (port 5601, https).
        inherit (inv) port;
        # Loopback-first bring-up (anubis/authelia exposure is a deliberate
        # follow-up, tdarr-style: dashboard speaks https natively, so the
        # decision later is about the proxy, not the protocol).
        listenAddress = "127.0.0.1";
        openFirewall = false;

        tls = {
          certificate = "/run/keys/wazuh-dashboard.crt";
          key = "/run/keys/wazuh-dashboard.key";
        };
        indexer = {
          hosts = indexerUrls;
          ca = "/run/keys/wazuh-indexer-root-ca.pem";
          # Same indexer service account the manager's filebeat ships with.
          usernameFile = "/run/keys/wazuh-indexer-username";
          passwordFile = "/run/keys/wazuh-indexer-password";
        };
        managers = [
          {
            url = "https://${inv.ipv4}";
            port = inv.apiPort;
            usernameFile = "/run/keys/wazuh-api-username";
            passwordFile = "/run/keys/wazuh-api-password";
          }
        ];
      };
    };

    # PERSISTENT SURFACES ON THE PASSED-THROUGH SPACE. The guest root is
    # ephemeral tmpfs, but TWO upstream state paths must SURVIVE reboots: the
    # indexer's /var/lib/wazuh-indexer (hard-coded by its module) and the
    # manager's /var/ossec (its setup script's copy-if-absent semantics keep
    # mounted contents intact). Each binds onto its canonical SIBLING
    # subdirectory of the shared /srv/logs. Neither bind carries
    # neededForBoot on purpose: that flag would pull the mount into the
    # initrd phase, where neither the virtiofs share nor its host-side source
    # directory exists yet — the share and both binds belong to the
    # local-fs/target phase, ordered by x-systemd.requires-mounts-for so a
    # bind cannot precede the share carrying /srv/logs (else it would
    # silently bind an empty tmpfs directory and discard writes). A failed
    # mount in that phase degrades to a logged unit failure rather than an
    # emergency shell. The mount-POINT directories are materialised by the
    # systemd fstab generator; the host-side SOURCE directories and their
    # uid-passthrough-safe modes live in hosts/dragonite's tmpfiles rules,
    # and the first-switch boot verification is checklist item 4 in this
    # file's header.
    fileSystems."/var/lib/wazuh-indexer" = lib.mkIf cfg.persistEvents {
      device = cfg.eventStorageDir;
      fsType = "none";
      options = [
        "bind"
        "x-systemd.requires-mounts-for=/srv/logs"
      ];
    };

    fileSystems."/var/ossec" = lib.mkIf cfg.persistOssecState {
      device = cfg.ossecStateDir;
      fsType = "none";
      options = [
        "bind"
        "x-systemd.requires-mounts-for=/srv/logs"
      ];
    };

    assertions = [
      {
        # Coverage: every ENABLED persistence source must lie under a share
        # hostPath this guest actually receives. Empty shares (non-fleet
        # adoption) fail LOUDLY here — see the entry comment above; do not
        # "fix" that into a silent skip.
        assertion =
          let
            persistedSources =
              (lib.optionals cfg.persistEvents [ cfg.eventStorageDir ])
              ++ (lib.optionals cfg.persistOssecState [ cfg.ossecStateDir ]);
            uncovered = builtins.filter (
              dir: !(builtins.any (root: builtins.elem root (ancestors-of dir)) shareHostPaths)
            ) persistedSources;
          in
          uncovered == [ ];
        message = "wazuh-server: persistence source director(y/ies) ${
          builtins.toJSON (
            builtins.filter (dir: !(builtins.any (root: builtins.elem root (ancestors-of dir)) shareHostPaths))
              (
                (lib.optionals cfg.persistEvents [ cfg.eventStorageDir ])
                ++ (lib.optionals cfg.persistOssecState [ cfg.ossecStateDir ])
              )
          )
        } do(es) not under ANY share hostPath declared for guest '${config.networking.hostName}' (shares: ${builtins.toJSON shareHostPaths}); the generated bind mounts would land on host paths the guest cannot see. Amend the inventory shares (common/config.nix hosts) or services.wazuh.eventStorageDir/.ossecStateDir.";
      }
      {
        # Identity drift guard (review C-1): the canonical record's ipv4 must
        # equal one of the guest roster's declared addresses — agents and the
        # dashboard manager URL both consume inv.ipv4, so a half-applied IP
        # move would silently split enrolment from the recorded identity.
        assertion = !guestEntryPresent || builtins.elem inv.ipv4 (map (ip: ip.address) (entry.ips or [ ]));
        message = "wazuh-server: services.wazuh.ipv4 '${inv.ipv4}' is not among guest '${config.networking.hostName}' inventory ips (addresses: ${
          builtins.toJSON (map (ip: ip.address) (entry.ips or [ ]))
        }); the agent manager target and the dashboard↔API URL would point somewhere the guest does not own. Keep common/config.nix hosts.${config.networking.hostName} and services.wazuh.ipv4 in step.";
      }
      {
        # Defence in depth: the bundle is server-only by construction; the
        # upstream module already asserts exclusivity with services.wazuh-agent,
        # but a clearer message at THIS seam names the module pairing.
        assertion = !(config.services.wazuh-agent.enable or false);
        message = "wazuh-server: services.wazuh-agent.enable is set on the same host as the bundled wazuh-server — mutually exclusive upstream (both own /var/ossec and the wazuh account); snorlax monitors ITSELF via the manager.";
      }
    ];
  };
}
