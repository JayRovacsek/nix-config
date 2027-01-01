{
  config,
  pkgs,
  self,
  ...
}:
let
  inherit (self.lib) merge;

  # Single source of truth for the local restic repository path: consumed by
  # both the backup job below and the metrics exporter further down, so the
  # two can never drift apart.
  repository = "/mnt/backup/restic/nextcloud";

  defaults = {
    exclude = [ ];
    extraBackupArgs = [ ];
    extraOptions = [ ];
    initialize = true;
    paths = [ ];
    pruneOpts = [
      "--keep-daily 7"
      "--keep-weekly 5"
      "--keep-monthly 12"
      "--keep-yearly 10"
    ];
  };

  nextcloud-local-disk-backup = {
    nextcloud-local-disk-backup = merge [
      defaults
      {
        backupPrepareCommand = "${pkgs.restic}/bin/restic -r ${repository} unlock";
        passwordFile = config.age.secrets.nextcloud-password.path;
        paths = [
          "/srv/nextcloud"
          "/var/lib/${builtins.hashString "md5" "nidoking"}/mysql"
          "/var/lib/${builtins.hashString "md5" "nidoking"}/nextcloud"
          "/var/lib/mysql-nextcloud"
          "/var/lib/nextcloud"
        ];
        inherit repository;
        timerConfig = null;
      }
    ];
  };
in
{

  age = {
    identityPaths = [
      "/agenix/id-ed25519-restic-primary"
    ];
    secrets = {
      nextcloud-password.file = ../../secrets/restic/nextcloud-password.age;
      logs-password.file = ../../secrets/restic/logs-password.age;
      wasabi-backup-env.file = ../../secrets/restic/wasabi-backup-env.age;
    };
  };

  services.restic.backups = merge [
    nextcloud-local-disk-backup
  ];

  # Scrutinise the repository above through the stock prometheus-restic-exporter
  # service (ngosang/restic-exporter, listening on 127.0.0.1:9753 via Alloy's
  # scrape config). Deliberate departure from the module default:
  #
  # refreshInterval — every refresh shells out to `restic snapshots`, a
  # CPU-heavy `restic stats` per snapshot and a full `restic check` taking
  # 20+ seconds; at the 60-second default that grind repeats almost
  # continuously. Hourly comfortably outlasts the backup cadence, while the
  # 15-second scrape interval keeps hitting cheap, cached metrics.
  services.prometheus.exporters.restic = {
    enable = false;
    listenAddress = "127.0.0.1";
    inherit repository;
    passwordFile = config.age.secrets.nextcloud-password.path;
    refreshInterval = 3600;
  };

  # /mnt/backup is not declared anywhere in this repo (no fileSystems entry,
  # autofs or fstab anywhere to be found), i.e. it is mounted out-of-band.
  # Without a declarative .mount unit there is nothing sensible to order the
  # service after, so gate on the mount being present instead; bring the unit
  # up with `systemctl restart prometheus-restic-exporter` once the mount has
  # first arrived, as conditions are not re-checked.
  systemd.services.prometheus-restic-exporter.serviceConfig.ConditionPathExists =
    "/mnt/backup/restic";
}
