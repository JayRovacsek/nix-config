# Host-local wiring for dragonite's MIXED guest fleet.
#
# Phase 3 of the guest backend abstraction plan (Task 3.1 + G2 finding 1):
# the guest rosters are DERIVED from the shared inventory
# (common/config.nix) — every fleet guest DECLARES its backend there
# ("container" | "microvm"), and this module partitions the inventory into
# the two adapter rosters instead of hardcoding names. The post-af8067c3
# twenty-name container roster (weezing = the tdarr controller/worker guest)
# grew with smeargle (backend-declared, inventory-derived); the invariant is
# unchanged: every fleet entry declares backend = "container", and every
# other inventory entry declares nothing and joins no fleet.
#
# Both host adapters are imported from here. The MICROVM-side import is
# CONDITIONAL on a non-empty microvm roster, deliberately: the pinned
# upstream host module (microvm.host.enable defaults true) adds real system
# surface unconditionally — kernel modules tap/vhost_net, the microvm
# system user, the qemu-bridge-helper setuid wrapper, /etc/qemu/bridge.conf,
# KSM, and the microvm@* template units — so importing it with an empty
# roster would drift dragonite's toplevel away from the container-only
# baseline the owner ruling mandates (single-cutover principle). Flip a
# guest's `backend` to "microvm" in the inventory and the adapter activates
# on the next rebuild; flip it back and the wiring disappears with zero
# residue. The exactly-one-backend assertions below still police the
# partition while the roster is empty.
#
# Assertion mechanics (lessons recorded in the handoff chain): records are
# strict { assertion, message } sets — bare booleans are a trap at this pin
# (.tmp/g2-remediation-notes.md, mechanism-deviation note) — and they are
# forced when the toplevel derivation is built (G1 fire-test lesson: light
# probes never force assertions).
{
  config,
  self,
  lib,
  ...
}:
let
  inherit (self.lib) guest-contract;

  inventory = self.common.config.hosts;

  # Derived rosters. guest-contract.backends-of validates every declared
  # backend value (and memoryMb positivity) across the whole inventory,
  # failing loudly on any offender — a typo can never silently orphan a
  # guest.
  containerNames = guest-contract.backends-of "container";
  microvmNames = guest-contract.backends-of "microvm";

  # Inventory memoryMb hints feed the microvm adapter's memOverrides sizing
  # seam (the adapters stay dumb per the Phase 2 handoff). The adapter
  # reconciles effective sizing against each guest's container.memoryMax
  # cap at eval time (G2 finding 1 resolution).
  memOverrides = lib.listToAttrs (
    lib.filter (hint: hint.value != null) (
      map (name: {
        inherit name;
        value = inventory.${name}.memoryMb or null;
      }) microvmNames
    )
  );

  # The microvm-side wiring module, imported ONLY when the microvm roster is
  # non-empty (see header): carries the adapter import plus the roster and
  # sizing assignments, whose options only exist once the adapter is in the
  # module set.
  microvmWiring = {
    imports = [ self.nixosModules.microvm-host ];
    config.microvm-host = {
      guests = microvmNames;
      inherit memOverrides;
      # Exactly-one-adapter parent emission — the collision guard's
      # sanctioned resolution #2 (.tmp/phase2-notes.md §seam item 5
      # predicted this would be needed at Task 3.1: any dragonite VLAN
      # serves guests on BOTH backends the moment one is flipped, and the
      # shared fragment's parent attachments accumulate via ++ per
      # adapter). container-host — imported unconditionally on this host —
      # owns the "10-wired" parent attachments; the adapter's
      # parentCoverageAssertions fail loudly if the delegation would ever
      # leave a roster VLAN unattached.
      emitParentVlanAttachments = false;
    };
  };
in
{
  imports = [
    self.nixosModules.container-host
  ]
  ++ lib.optionals (microvmNames != [ ]) [ microvmWiring ];

  # The container roster remains the adapter's injection point; it is now
  # inventory-derived rather than hand-listed. container-host's silent
  # unknown-name skip is preserved for other consumers — on dragonite the
  # assertions below make hand-editing the roster a loud eval failure
  # instead, because the inventory is the single source of truth here.
  # NB: assigned INSIDE the explicit config attrset — a module may not mix
  # top-level option shorthand (container-host.*) with an explicit `config`
  # key (the module system rejects the mixture outright).
  config = {
    container-host = {
      guests = containerNames;
    };

    assertions = [
      # (a) Exactly-one-backend, at the derivation level: the two derived
      # rosters are disjoint by partition construction (an inventory entry
      # declares exactly one backend); this asserts the partition itself
      # as belt-and-braces against a future derivation bug, naming any
      # guest that somehow resolves to both sets. NB: lib.disjointList does
      # NOT exist at this nixpkgs pin (verified empirically) —
      # intersectLists == [ ] is the same test with helpers that do.
      {
        assertion = lib.intersectLists containerNames microvmNames == [ ];
        message = "dragonite: guest fleet partition VIOLATED — these guests resolve to BOTH backend sets (${builtins.toJSON (lib.intersectLists containerNames microvmNames)}). Each guest may appear in exactly one backend (plan §3 single-inventory/disjoint-sets invariant; Task 3.1). Fix the backend declarations in common/config.nix.";
      }
      # (a′)+(b) The CONTAINER adapter's final roster must EQUAL the
      # inventory-derived container set. The derived sets consist of
      # inventory keys by construction, so equality subsumes the subset
      # requirement; it also catches manual additions/removals/merges of
      # the roster option (list assignments CONCATENATE across modules),
      # naming every drifting guest in both directions.
      {
        assertion = config.container-host.guests == containerNames;
        message = "dragonite: container-host.guests (${builtins.toJSON config.container-host.guests}) has DRIFTED from the inventory-derived container roster (${builtins.toJSON containerNames}) — extra=${builtins.toJSON (lib.subtractLists containerNames config.container-host.guests)}, missing=${builtins.toJSON (lib.subtractLists config.container-host.guests containerNames)}. Declare/remove `backend` entries in common/config.nix instead of editing rosters by hand (unknown names would be silently skipped by the adapter; dragonite demands loudness).";
      }
    ]
    ++ lib.optionals (microvmNames != [ ]) [
      # Mirror guard for the microvm side, assertable only when the
      # adapter (and hence its options) are imported.
      {
        assertion = config.microvm-host.guests == microvmNames;
        message = "dragonite: microvm-host.guests (${builtins.toJSON config.microvm-host.guests}) has DRIFTED from the inventory-derived microvm roster (${builtins.toJSON microvmNames}) — extra=${builtins.toJSON (lib.subtractLists microvmNames config.microvm-host.guests)}, missing=${builtins.toJSON (lib.subtractLists config.microvm-host.guests microvmNames)}. Declare/remove `backend` entries in common/config.nix instead of editing rosters by hand.";
      }
    ];
  };
}
