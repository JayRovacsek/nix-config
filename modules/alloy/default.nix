{
  config,
  lib,
  self,
  ...
}:
let
  inherit (self.common.config.services)
    harmonia
    loki
    prometheus
    telegraf
    ;

  blocky-enabled = config.services.blocky.enable;
  cadvisor-enabled = config.services.cadvisor.enable;
  clamav-enabled = config.services.clamav.daemon.enable;
  harmonia-enabled = config.services.harmonia.cache.enable;
  mysql-enabled = config.services.prometheus.exporters.mysqld.enable;
  nextcloud-enabled = config.services.prometheus.exporters.nextcloud.enable;
  nginx-enabled = config.services.nginx.enable;
  # The nginx-geo module is only imported on opted-in hosts; an ungated
  # config.services.nginx-geo.* reference would throw "undefined option" on
  # evaluations that lack the module (including the nixosConfigurations test
  # hosts), so gate on option presence first, then on enablement.
  nginx-geo-module-present = lib.hasAttrByPath [ "services" "nginx-geo" ] config;
  nginx-geo-enabled = nginx-geo-module-present && config.services.nginx-geo.enable;
  node-enabled = config.services.prometheus.exporters.node.enable;
  redis-enabled = config.services.prometheus.exporters.redis.enable;
  restic-enabled = config.services.prometheus.exporters.restic.enable;
  # TODO: change this so it checks for zfs also.
  telegraf-enabled = config.services.telegraf.enable;

  blocky-prom-config = {
    job_name = "blocky";
    scheme = "http";

    static_configs = [
      {
        labels.host = config.networking.hostName;
        targets = [
          "127.0.0.1:${builtins.toString config.services.blocky.settings.ports.http}"
        ];
      }
    ];
  };

  cadvisor-prom-config = {
    job_name = "cadvisor";
    scheme = "http";

    static_configs = [
      {
        labels.host = config.networking.hostName;
        targets = [
          "127.0.0.1:${builtins.toString config.services.cadvisor.port}"
        ];
      }
    ];
  };

  harmonia-prom-config = {
    job_name = "harmonia";
    scheme = "http";

    static_configs = [
      {
        labels.host = config.networking.hostName;
        targets = [
          "127.0.0.1:${builtins.toString harmonia.port}"
        ];
      }
    ];
  };

  clamav-promtail-config = {
    job_name = "clamd";
    static_configs = [
      {
        labels = {
          __path__ = config.services.clamav.daemon.settings.LogFile;
          host = config.networking.hostName;
          job = "clamd";
        };
        targets = [ "127.0.0.1" ];
      }
    ];
  };

  mysql-prom-config = {
    job_name = "mysql";
    scheme = "http";
    static_configs = [
      {
        labels.host = config.networking.hostName;
        targets = [
          "127.0.0.1:${builtins.toString config.services.prometheus.exporters.mysqld.port}"
        ];
      }
    ];
  };

  nextcloud-prom-config = {
    job_name = "nextcloud";
    scheme = "http";
    static_configs = [
      {
        labels.host = config.networking.hostName;
        targets = [
          "127.0.0.1:${builtins.toString config.services.prometheus.exporters.nextcloud.port}"
        ];
      }
    ];
  };

  nginx-prom-config = {
    job_name = "nginx";
    scheme = "http";
    static_configs = [
      {
        labels.host = config.networking.hostName;
        targets = [
          "127.0.0.1:${builtins.toString config.services.prometheus.exporters.nginx.port}"
        ];
      }
    ];
  };

  # Loopback exposition of the nginx-geo origin counter (see
  # modules/nginx-geo/default.nix); the `host` label rides on Alloy
  # injection exactly like every other push-style job above.
  nginx-geo-prom-config = {
    job_name = "nginx-geo";
    scheme = "http";
    static_configs = [
      {
        labels.host = config.networking.hostName;
        targets = [
          "127.0.0.1:${builtins.toString config.services.nginx-geo.port}"
        ];
      }
    ];
  };

  # Tail the JSON access log. Alloy 1.22's static converter supports the json
  # stage, but it doesn't reliably promote labels here, so the JSON fields
  # (status, method, uri, remote_addr, server_name, http_user_agent,
  # request_time, body_bytes_sent) stay in the log line and are parsed in
  # Grafana with `| json` at query time (proven to work).
  nginx-access-promtail-config = {
    job_name = "nginx-access";
    static_configs = [
      {
        labels = {
          __path__ = "/var/log/nginx/access.log";
          host = config.networking.hostName;
          job = "nginx-access";
        };
        targets = [ "127.0.0.1" ];
      }
    ];
  };

  node-prom-config = {
    job_name = "node";
    scheme = "http";
    static_configs = [
      {
        labels.host = config.networking.hostName;
        targets = [
          "127.0.0.1:${builtins.toString config.services.prometheus.exporters.node.port}"
        ];
      }
    ];
  };

  redis-prom-config = {
    job_name = "redis";
    scheme = "http";
    static_configs = [
      {
        labels.host = config.networking.hostName;
        targets = [
          "127.0.0.1:${builtins.toString config.services.prometheus.exporters.redis.port}"
        ];
      }
    ];
  };

  restic-prom-config = {
    job_name = "restic";
    scheme = "http";
    static_configs = [
      {
        labels.host = config.networking.hostName;
        targets = [
          "127.0.0.1:${builtins.toString config.services.prometheus.exporters.restic.port}"
        ];
      }
    ];
  };

  zfs-telegraf-config = {
    job_name = "zfs";
    scheme = "http";
    static_configs = [
      {
        labels.host = config.networking.hostName;
        targets = [ "127.0.0.1:${builtins.toString telegraf.output.prometheus.port}" ];
      }
    ];
  };
in
{
  # alloy runs as a DynamicUser, so it can only read log files it is granted
  # via supplementary groups. The clamd and nginx access logs are both 0640
  # (nginx uses UMask 0027), so alloy needs the matching group to tail them.
  systemd.services.alloy.serviceConfig.SupplementaryGroups = lib.mkForce (
    [ "systemd-journal" ]
    ++ (lib.optional clamav-enabled "clamav")
    ++ (lib.optional nginx-enabled "nginx")
  );

  services.alloy = {
    enable = true;

    # Alloy 1.22.0's `validate` command defaults to the River (alloy) config
    # format and no longer detects JSON from the file extension. The NixOS
    # module runs `alloy validate <path>` without `--config.format`, so it
    # parses our static JSON config as River and rejects every `:`. Disable
    # the build-time check; `alloy run` still receives `--config.format=static`
    # via extraFlags below.
    checkConfig = false;

    extraFlags = [
      "--config.format=static"
    ];

    configPath = builtins.toFile "settings.json" (
      builtins.toJSON {
        integrations.node_exporter.enabled = true;

        logs.configs = [
          {
            name = "logging";
            clients = [
              {
                url = "${loki.protocol}://${loki.ipv4}:${builtins.toString loki.port}/${loki.push-api}";
              }
            ];
            positions.filename = "\${STATE_DIRECTORY}/loki_positions.yaml";
            scrape_configs = [
              {
                job_name = "journal";
                journal = {
                  max_age = "12h";
                  labels = {
                    host = config.networking.hostName;
                    job = "systemd-journal";
                  };
                };
                relabel_configs =
                  lib.mapAttrsToList
                    (source: target: {
                      source_labels = lib.singleton source;
                      target_label = target;
                    })
                    {
                      "__journal__systemd_unit" = "systemd_unit";
                      "__journal__systemd_user_unit" = "systemd_user_unit";
                    };
              }
            ]
            ++ (lib.optional clamav-enabled clamav-promtail-config)
            ++ (lib.optional nginx-enabled nginx-access-promtail-config);
          }
        ];

        metrics = {
          global = {
            remote_write = [
              {
                url = "${prometheus.protocol}://${prometheus.ipv4}:${builtins.toString prometheus.port}/${prometheus.write-api}";
              }
            ];
            scrape_interval = "15s";
            scrape_timeout = "5s";
          };

          configs = [
            {
              name = "prometheus_scrape_configs";
              scrape_configs =
                (lib.optional blocky-enabled blocky-prom-config)
                ++ (lib.optional cadvisor-enabled cadvisor-prom-config)
                ++ (lib.optional harmonia-enabled harmonia-prom-config)
                ++ (lib.optional mysql-enabled mysql-prom-config)
                ++ (lib.optional nextcloud-enabled nextcloud-prom-config)
                ++ (lib.optional nginx-enabled nginx-prom-config)
                ++ (lib.optional nginx-geo-enabled nginx-geo-prom-config)
                ++ (lib.optional node-enabled node-prom-config)
                ++ (lib.optional redis-enabled redis-prom-config)
                ++ (lib.optional restic-enabled restic-prom-config)
                ++ (lib.optional telegraf-enabled zfs-telegraf-config);
            }
          ];
        };
      }
    );
  };
}
