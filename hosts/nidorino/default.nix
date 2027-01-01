{ self, ... }:
{
  imports = with self.nixosModules; [
    ./authelia.nix
    agenix
    alloy
    authelia
    container-guest
    nginx
    nginx-geo
    nix-topology
    time
    timesyncd
  ];

  networking.hostName = "nidorino";

  services.nginx.statusPage = true;

  # The synthesised localhost status stub is a 127.0.0.1-only scrape
  # endpoint; the repo vhostOptions default of enableAuthelia=true injected
  # authelia includes into its locations, which (a) made no sense for an
  # internal endpoint and (b) tripped the build-time gixy
  # proxy_set_header_redefinition checks on nested proxy_set_header drops.
  # Disabling auth here removes both findings at the source, without
  # allowlisting.
  services.nginx.virtualHosts.localhost.enableAuthelia = false;

  system.stateVersion = "24.05";
}
