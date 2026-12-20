{ lib, ... }:
{
  options.services.nginx-geo = {
    # Enabled by importing the module: modules/nginx-geo/default.nix assigns
    # services.nginx-geo.enable = true internally (house pattern, cf.
    # modules/nginx assigning prometheus.exporters.nginx.enable). It is NOT
    # auto-wired to services.nginx.enable, so importing the nginx module alone
    # never activates it; a host that must opt out overrides with higher
    # priority (e.g. lib.mkForce false).
    enable = lib.mkEnableOption ''
      the nginx-geo external-request origin counter. Counts requests per ISO
      country from the local nginx JSON access log against the pinned
      geolite-legacy database and exports Prometheus counters on loopback
      for Alloy to scrape (job "nginx-geo").
    '';

    port = lib.mkOption {
      type = lib.types.port;
      default = 9119;
      description = ''
        Loopback TCP port the counter daemon serves /metrics on. Alloy scrapes
        127.0.0.1:this-port as job "nginx-geo"; keep it free of clashes with
        other exporters on the fleet before changing.
      '';
    };
  };
}
