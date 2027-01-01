{
  config,
  pkgs,
  self,
  ...
}:
let
  inherit (self.common.config.services) grafana loki prometheus;

  # Lift the Grafana dashboard bundled with harmonia straight out of the
  # pinned source tarball the package builds from — same src, no second
  # fetcher, no rebuild of the cache binary. Breaks loudly at build time
  # if a future harmonia bump moves this file; re-check the path on bumps.
  harmonia-dashboard =
    pkgs.runCommand "harmonia-grafana-dashboard.json"
      {
        src = pkgs.harmonia.src;
      }
      ''
        install -Dm444 "$src/harmonia-cache/harmonia-grafana-dashboard.json" "$out"
      '';
in
{
  age.secrets = {
    grafana-admin-password = {
      file = ../../secrets/grafana/admin-password.age;
      owner = config.systemd.services.grafana.serviceConfig.User;
    };
    grafana-secret-key = {
      file = ../../secrets/grafana/grafana-secret-key.age;
      owner = config.systemd.services.grafana.serviceConfig.User;
    };
  };

  networking.firewall.allowedTCPPorts = [
    config.services.grafana.settings.server.http_port
  ];

  services.grafana = {
    enable = true;

    provision = {
      enable = true;

      dashboards.settings.providers = [
        {
          name = "Blocky (v2)";
          options.path = ./dashboards/blocky-v2.json;
        }
        {
          name = "Node Exporter";
          options.path = ./dashboards/node-exporter.json;
        }
        {
          name = "ZFS";
          options.path = ./dashboards/zfs.json;
        }
        {
          name = "Nextcloud (rev2)";
          options.path = ./dashboards/nextcloud-rev2.json;
        }
        {
          name = "Container Load";
          options.path = ./dashboards/container-load.json;
        }
        {
          name = "Nginx Access Logs";
          options.path = ./dashboards/nginx.json;
        }
        {
          name = "AI Inference (halogen-flash)";
          options.path = ./dashboards/halogen-flash.json;
        }
        {
          name = "Harmonia";
          options.path = "${harmonia-dashboard}";
        }
        {
          name = "Restic Exporter";
          options.path = ./dashboards/restic-exporter.json;
        }
      ];

      datasources.settings.datasources = [
        {
          name = "Loki";
          type = "loki";
          access = "proxy";
          url = "${loki.protocol}://${loki.ipv4}:${builtins.toString loki.port}";
        }
        {
          name = "Prometheus";
          type = "prometheus";
          access = "proxy";
          url = "${prometheus.protocol}://${prometheus.ipv4}:${builtins.toString prometheus.port}";
        }
      ];
    };

    settings = {
      "auth.anonymous".enabled = false;
      alerting.enabled = false;
      analytics.reporting_enabled = false;

      security = {
        admin_password = "$__file{${config.age.secrets.grafana-admin-password.path}}";
        admin_user = "admin";
        secret_key = "$__file{${config.age.secrets.grafana-secret-key.path}}";
      };

      server = {
        root_url = "https://grafana.rovacsek.com";
        domain = "grafana.rovacsek.com";
        enable_gzip = true;
        # TODO: Revert to true once I've resolved auth in-front of these services
        enforce_domain = false;
        http_addr = "0.0.0.0";

        inherit (grafana) protocol;
        http_port = grafana.port;
      };

      users.auto_assign_org_role = "Editor";
      unified_alerting.enabled = true;
    };
  };
}
