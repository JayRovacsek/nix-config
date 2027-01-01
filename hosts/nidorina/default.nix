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
  # scope — the fabric is RFC1918 and unannounced at the edge. Defence in
  # depth further source-restricts the dispatcher port: 9081 is kept OUT of
  # allowedTCPPorts so no source-agnostic accept exists, and a scoped iptables
  # rule (plain `iptables`, not the ip46tables helper: the source match is
  # IPv4-only) admits the port only from services.anubis.ipv4. The rule is
  # appended to the nixos-fw chain immediately before the catch-all reject
  # (this pin's firewall backend is iptables); every other source remains
  # denied by the default firewall policy.
  networking.firewall = {
    allowedTCPPorts = [ ];
    extraCommands =
      let
        anubis = self.common.config.services.anubis;
      in
      ''
        iptables -w -A nixos-fw -p tcp --dport ${builtins.toString anubis.dispatcherPort} -s ${anubis.ipv4} -j nixos-fw-accept
      '';
  };

  system.stateVersion = "24.05";
}
