{
  config,
  lib,
  self,
  ...
}:
let
  inherit (self.common.config.services) loki prometheus telegraf;

  blocky-enabled = config.services.blocky.enable;
  cadvisor-enabled = config.services.cadvisor.enable;
  clamav-enabled = config.services.clamav.daemon.enable;
  hydra-enabled = config.services.hydra.enable;
  mysql-enabled = config.services.prometheus.exporters.mysqld.enable;
  nextcloud-enabled = config.services.prometheus.exporters.redis.enable;
  nginx-enabled = config.services.nginx.enable;
  node-enabled = config.services.prometheus.exporters.node.enable;
  redis-enabled = config.services.prometheus.exporters.redis.enable;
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

  hydra-prom-config = {
    job_name = "hydra";
    metrics_path = "/prometheus";
    scheme = "http";
    static_configs = [
      {
        labels.host = config.networking.hostName;

        targets = [ "127.0.0.1:${builtins.toString config.services.hydra.port}" ];
      }
    ];
  };

  hydra-notify-prom-config = {
    job_name = "hydra_notify";
    scheme = "http";
    static_configs = [
      {
        labels.host = config.networking.hostName;
        targets = [ "127.0.0.1:${builtins.toString config.services.hydra.port}" ];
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

  # Tail the JSON access log. Alloy 1.22's static converter does not support
  # the useragent, geoip, labels or structured_metadata stages (verified with
  # `alloy validate --config.format=static`). The json stage below promotes a
  # curated set of fields (method, remote_addr, server_name, status, uri) to
  # Loki labels at ingestion, so the grouping panels don't parse at query time.
  # http_user_agent (along with request_time and body_bytes_sent) intentionally
  # stays in the log line rather than as a label, to limit stream cardinality;
  # the top-UA panel parses it with `| json`, and the numeric panels use
  # `| json | unwrap`.
  nginx-access-promtail-config = {
    job_name = "nginx-access";
    pipeline_stages = [
      {
        json = {
          expressions = {
            method = "method";
            remote_addr = "remote_addr";
            server_name = "server_name";
            status = "status";
            uri = "uri";
          };
        };
      }
    ];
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
                ++ (lib.optionals hydra-enabled [
                  hydra-prom-config
                  hydra-notify-prom-config
                ])
                ++ (lib.optional mysql-enabled mysql-prom-config)
                ++ (lib.optional nextcloud-enabled nextcloud-prom-config)
                ++ (lib.optional nginx-enabled nginx-prom-config)
                ++ (lib.optional node-enabled node-prom-config)
                ++ (lib.optional redis-enabled redis-prom-config)
                ++ (lib.optional telegraf-enabled zfs-telegraf-config);
            }
          ];
        };
      }
    );
  };
}
