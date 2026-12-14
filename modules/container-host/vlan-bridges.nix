# Shared, backend-neutral VLAN/bridge networkd emission.
#
# Hoisted out of the inline fold bodies in hosts/dragonite/containers.nix
# during Phase 1b (plan §3 invariant "Network definitions hoisted") so the
# container-host adapter AND the future microvm-host adapter consume ONE
# definition site instead of drifting duplicates. Emits byte-equivalent defs
# to the pre-extraction inline logic.
#
# CONSUMPTION CONTRACT (for Phase 2 microvm-host and any future adapter):
#
#   - Pure function of plain arguments: takes `{ lib }` plus a vlans list
#     (and optionally a parent unit name). It declares NO options and has
#     NO package dependencies, so adapters import it by path without
#     dragging anything container-specific along:
#
#         let
#           netdefs = import ../container-host/vlan-bridges.nix { inherit lib; };
#         in
#         {
#           systemd.network = netdefs.mkVlanBridgeDefs { inherit vlans; };
#         }
#
#   - `vlans` is a list of `{ name, vlan-tag, bridge }` records — the VLAN
#     intents of the guest subset THIS adapter hosts (typically derived from
#     the inventory's `networks` entries for the adapter's guests, with
#     `bridge = "br-<name>"`). Emission iterates the list in the given
#     order; order only affects accumulation order in the parent unit's
#     `vlan` attachment list, never values.
#
#   - `parent` (default "10-wired") names the host unit that carries the
#     VLAN children. WARNING for multi-adapter hosts (Phase 3 mixed fleet):
#     the parent attachment ACCUMULATES via ++, so two adapters emitting the
#     SAME parent unit for the SAME VLAN would duplicate entries. Adapters
#     co-hosted on one machine must either pass distinct `parent` names or
#     arrange for exactly one adapter to emit parent attachments.
#
# Emitted units (unchanged from the inline originals):
#
#   netdevs: "00-<vlan>"   — the VLAN device (Kind = "vlan", Id = vlan-tag)
#            "10-<bridge>" — the bridge the VLAN interfaces join
#   networks: "<parent>"   — parent NIC gets each VLAN attached
#             "20-<vlan>"   — VLAN interface joins the bridge
#             "30-<bridge>" — bridge match unit
{ lib }:
rec {
  # Netdev defs: one VLAN device plus one bridge per VLAN.
  mkVlanNetDefs =
    vlans:
    builtins.foldl' (
      acc: vlan:
      lib.recursiveUpdate acc {
        #
        # VLAN netdev
        #
        "00-${vlan.name}" = {
          netdevConfig = {
            Kind = "vlan";
            Name = vlan.name;
          };

          vlanConfig.Id = vlan.vlan-tag;
        };

        #
        # Bridge netdev
        #
        "10-${vlan.bridge}" = {
          netdevConfig = {
            Kind = "bridge";
            Name = vlan.bridge;
          };
        };
      }
    ) { } vlans;

  # Network defs: parent-VLAN attachment accumulation plus per-VLAN bridge
  # joins and bridge matches.
  mkVlanNetworks =
    vlans: parent:
    builtins.foldl' (
      acc: vlan:
      lib.recursiveUpdate acc {
        #
        # Parent NIC gets VLAN attached
        #
        "${parent}" = {
          vlan = (acc.${parent}.vlan or [ ]) ++ [ vlan.name ];
        };

        #
        # VLAN interface joins bridge
        #
        "20-${vlan.name}" = {
          matchConfig.Name = vlan.name;

          networkConfig = {
            Bridge = vlan.bridge;
          };
        };

        #
        # Bridge config
        #
        "30-${vlan.bridge}" = {
          matchConfig.Name = vlan.bridge;
        };
      }
    ) { } vlans;

  # Convenience wrapper producing a systemd.network attrset fragment.
  mkVlanBridgeDefs =
    {
      vlans,
      parent ? "10-wired",
    }:
    {
      netdevs = mkVlanNetDefs vlans;
      networks = mkVlanNetworks vlans parent;
    };
}
