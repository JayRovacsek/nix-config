{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.nginx-geo;
in
{
  # Option declarations live in options/, imported per the repo pattern (cf.
  # modules/nginx importing ../../options/modules/nginx).
  imports = [ ../../options/modules/nginx-geo ];

  config = lib.mkMerge [
    # House pattern (cf. modules/nginx assigning prometheus.exporters.nginx):
    # importing this module enables the counter daemon; hosts carry no
    # per-host stanza. Opting out requires a higher-priority override.
    { services.nginx-geo.enable = true; }

    (lib.mkIf cfg.enable {
      systemd.services.nginx-geo = {
        description = "Counts external nginx requests per origin country (legacy GeoLite trie) for the Grafana geomap";
        wantedBy = [ "multi-user.target" ];
        after = [ "network.target" ];

        serviceConfig = {
          ExecStart = lib.concatStringsSep " " [
            "${pkgs.python3}/bin/python3"
            "${./nginx_geo_counter.py}"
            "--db-path ${pkgs.geolite-legacy}/share/GeoIP/GeoIP.dat"
            "--log-path /var/log/nginx/access.log"
            # Absolute StateDirectory mount point: with DynamicUser +
            # StateDirectory, systemd bind-mounts /var/lib/nginx-geo (physically
            # /var/lib/private/nginx-geo) into the service namespace, so this
            # path is stable inside the unit regardless of the ephemeral UID.
            "--state-file /var/lib/nginx-geo/state.json"
            "--port ${toString cfg.port}"
          ];
          Restart = "always";
          RestartSec = "5s";
          Type = "simple";

          # Ephemeral identity, mirroring the alloy module's log-access pattern:
          # the nginx JSON access log is 0640 root:nginx (nginx UMask 0027), so
          # joining the nginx group is what grants read access (see
          # modules/alloy/default.nix SupplementaryGroups rationale).
          DynamicUser = true;
          SupplementaryGroups = [ "nginx" ];
          StateDirectory = "nginx-geo";

          # Sandboxing consistent with the repo's hardened daemons: strict
          # read-only system tree, writable only through the declared state
          # directory; the daemon itself confines its socket to 127.0.0.1.
          NoNewPrivileges = true;
          ProtectSystem = "strict";
          ReadWritePaths = [ "/var/lib/nginx-geo" ];
          ProtectHome = true;
          PrivateTmp = true;
          ProtectKernelTunables = true;
          ProtectKernelModules = true;
          ProtectControlGroups = true;
          RestrictSUIDSGID = true;
          LockPersonality = true;
          MemoryDenyWriteExecute = true;
        };
      };
    })
  ];
}
