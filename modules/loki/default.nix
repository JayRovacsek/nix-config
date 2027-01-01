{ config, self, ... }:
let
  inherit (self.common.config.services) loki;
in
{
  networking.firewall.allowedTCPPorts = [
    config.services.loki.configuration.server.http_listen_port
  ];

  services.loki = {
    # TODO: make this better at being described in common config attributes
    dataDir = "/srv/logs/loki";

    enable = true;
    configuration = {
      auth_enabled = false;

      analytics.reporting_enabled = false;

      common = {
        instance_addr = "127.0.0.1";
        path_prefix = "/tmp/loki";
        replication_factor = 1;

        ring = {
          instance_addr = "127.0.0.1";
          kvstore.store = "inmemory";
        };

        storage.filesystem = {
          chunks_directory = "${config.services.loki.dataDir}/chunks";
          rules_directory = "${config.services.loki.dataDir}/rules";
        };
      };

      limits_config = {
        allow_structured_metadata = false;
        max_query_series = 100000;
        # Purge chunks older than this via the compactor. Previously unset,
        # leaving /srv/logs growing without bound (surveyed 2027-01-01);
        # 365d mirrors the Prometheus retentionTime in modules/prometheus.
        retention_period = "365d";
      };

      # Loki 3.x gates retention purging behind the compactor: without
      # retention_enabled, limits_config.retention_period is enforced for
      # queries only and never deletes chunks/indexes from disk.
      compactor = {
        retention_enabled = true;
      };

      schema_config.configs = [
        {
          from = "2020-10-24";
          index = {
            prefix = "index_";
            period = "24h";
          };
          object_store = "filesystem";
          schema = "v12";
          store = "tsdb";
        }
        {
          from = "2024-06-26";
          index = {
            prefix = "index_";
            period = "24h";
          };
          object_store = "filesystem";
          schema = "v13";
          store = "tsdb";
        }
      ];

      server = {
        http_listen_address = "0.0.0.0";
        http_listen_port = loki.port;
      };
    };
  };

  users = {
    groups.${config.services.loki.group} = {
      inherit (loki.user) gid;
    };
    users.${config.services.loki.user} = {
      inherit (loki.user) uid;
    };
  };

}
