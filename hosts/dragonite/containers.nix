# Host-local wiring for dragonite's container fleet.
#
# All guest orchestration — state seeding tmpfiles, agenix identity rules,
# container@<name> unit overrides, stale-veth cleanup and the VLAN/bridge
# networkd defs — moved to the container-host adapter at
# modules/container-host in Phase 1b of the guest backend abstraction plan.
# What remains here is irreducible host-local configuration: import the
# adapter and declare the guest roster this host runs as nspawn containers.
#
# The roster becomes inventory-driven (per-guest `backend` flag) in Phase 3
# of the plan; until then it stays with the consuming host. Keep it aligned
# with the `hosts` inventory in common/config.nix — unknown names are skipped.
{ self, ... }:
{
  imports = [ self.nixosModules.container-host ];

  container-host.guests = [
    "bellsprout"
    "clefairy"
    "goldeen"
    "hoothoot"
    "igglybuff"
    "machop"
    "mankey"
    "meowth"
    "mr-mime"
    "natu"
    "nidoking"
    "nidorina"
    "nidorino"
    "oddish"
    "poliwag"
    "porygon"
    "slowpoke"
    "staryu"
    "tentacruel"
    "weezing"
  ];
}
