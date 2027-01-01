# Thin Wazuh agent wrapper (velociraptor-client pattern): imports the
# upstream agent module and enables it with the manager address/ports fed
# from the canonical identity record (common/config.nix services.wazuh), so
# every adopting agent agrees on WHERE to report without per-host literals.
#
# SHIP-STATUS: deliberately wired NOWHERE yet. Adoption is a deliberate
# fleet-wide follow-up in the common-pattern mould of modules/logging
# (inject the module where hosts import it); importing THIS module opts the
# host in, which is also why enable is hard-coded true here.
#
# Enrollment policy beyond the basics (registration.agentName, groups,
# caFile/certFile verification, agentAuthPasswordFile) stays per-host: each
# adopting host amends services.wazuh-agent.registration at adoption time.
# Note the upstream caFile semantics — null means NO verification at all,
# so production adoption should distribute the manager CA and set it.
{
  pkgs,
  self,
  ...
}:
let
  # Canonical identity record (shared inventory).
  inv = self.common.config.services.wazuh;
  system = pkgs.stdenv.hostPlatform.system;
in
{
  imports = [
    self.inputs.wazuh.nixosModules.wazuh-agent
  ];

  config.services.wazuh-agent = {
    enable = true;

    # Same package-pinning note as modules/wazuh-server: the upstream agent
    # module supplies the package via mkDefault, so pin it PLAINLY here
    # (equal priorities would collide at merge).
    package = self.inputs.wazuh.packages.${system}.wazuh-agent;

    manager = {
      # The server guest's recorded address (hosts.snorlax.ips.address). An
      # IP rather than snorlax.local: fleet DNS registration rides on the
      # blocky roster, and pinning the manager endpoint to the inventory IP
      # keeps enrolment alive even if a guest's DHCP lease or DNS moves.
      host = inv.ipv4;
      port = inv.agentPort;
    };

    registration = {
      # Enrollment goes to the manager itself (host unset); the port is still
      # carried explicitly so the canonical record owns it.
      port = inv.enrollmentPort;
    };
  };
}
