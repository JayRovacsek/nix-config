{ config, self, ... }:
let
  inherit (self.common.config.services) exporters-node prometheus;
in
{
  networking.firewall.allowedTCPPorts = [ config.services.prometheus.port ];

  services.prometheus = {
    enable = true;

    # TODO: mount /srv/logs as stateDir

    exporters.node = {
      inherit (exporters-node) port;
      enable = true;
      enabledCollectors = [
        "systemd"
        "processes"
      ];
      openFirewall = true;
    };

    extraFlags = [ "--web.enable-remote-write-receiver" ];

    inherit (prometheus) port;

    retentionTime = "365d";
  };
}
