{ self, ... }:
{
  imports =
    (with self.nixosModules; [
      acme
      agenix
      alloy
      ddclient
      container-guest
      nginx
      nginx-geo
      nix-topology
      time
      timesyncd
      tmp-tmpfs
    ])
    ++ [ ./nginx.nix ];

  networking.hostName = "nidorina";

  # Post-challenge dispatcher listener (generated in nginx.nix): plain HTTP
  # bound strictly to the r-proxy fabric address, admitting only the single
  # Anubis instance's hairpin hop from natu. The bind address is the primary
  # scope — the fabric is RFC1918 and unannounced at the edge.
  networking.firewall.allowedTCPPorts = [
    self.common.config.services.anubis.dispatcherPort
  ];

  system.stateVersion = "24.05";
}
