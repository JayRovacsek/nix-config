# MicroVM host adapter — the host-side half of the qemu backend.
#
# Phase 2 of the guest backend abstraction plan (§3, Task 2.2). Peers the
# container-host adapter (modules/container-host) on equal footing: hosts
# import this module and declare the guest roster via
# `microvm-host.guests`; the module folds the roster into declarative
# `microvm.vms.<name>` entries (upstream nixosModules.host machinery) and
# emits every host-side artefact the guest fleet needs. Inventory-driven
# backend SELECTION (a per-guest `backend` flag deciding which adapter's
# roster a guest lands in) is a Phase 3 concern, and it landed THERE:
# hosts/dragonite/containers.nix derives both adapters' rosters from the
# inventory `backend` declarations and hosts the exactly-one-backend
# assertions. The `guests` roster option remains this adapter's injection
# seam (mirroring `container-host.guests`), unchanged.
#
# What this adapter does:
#
#   - imports the pinned upstream HOST module
#     (self.inputs.microvm.nixosModules.host) and folds the roster into
#     microvm.vms.<name> with autostart, per-guest memory sizing
#     (microvm-host.memOverrides / defaultMem — the seam consuming hosts
#     feed from the inventory's `memoryMb` declarations; dragonite does,
#     see hosts/dragonite/containers.nix — note the sizing knob at this pin
#     is upstream's `microvm.mem`, the old `memSlotsMB` vocabulary does not
#     exist here), the primary agenix identity injection, the host
#     directory import and the microvm-guest wrapper, and
#     nixpkgs.config parity (allowUnfree/cudaSupport) with the
#     container-host synthesis;
#   - REPLIES on upstream for guest launch ordering: the recovered legacy
#     hand-rolled ordering (microvm@<n> after the tap/macvtap/pci/
#     virtiofsd template units) is BUILT INTO the current upstream host
#     module — microvm@ requires+wants all five prerequisite template
#     units, and install-microvm-<name> materialises them first. This
#     adapter verifies that contract with eval assertions (below) instead
#     of re-declaring it, so a future pin bump that drops the ordering
#     fails loudly at eval rather than racing at boot. The legacy
#     macvtap-race handling (microvm-macvtap-interfaces@ sequenced after
#     sys-devices-virtual-net-*.device units) is OBSOLETE: guests attach
#     via TAPs on bridges that networkd already manages, the tap-creation
#     unit runs strictly before microvm@, and upstream's tap-up script
#     deletes stale interfaces itself — there is no macvlan-netdev
#     creation race left to paper over.
#   - emits the VLAN/bridge networkd defs through the SHARED fragment
#     (modules/container-host/vlan-bridges.nix — single definition site,
#     plan §3 invariant) plus a per-guest networkd unit joining each
#     VLAN-backed guest's tap to its br-<vlan> bridge (upstream idiom:
#     examples/microvms-host.nix matches tap names onto a bridge);
#   - implements the G1-remediation multi-adapter COLLISION GUARD: the
#     fragment's parent-unit vlan attachment list ACCUMULATES via ++, so
#     when container-host and microvm-host co-host on one machine and both
#     attach the same VLAN to the same parent ("10-wired"), entries would
#     duplicate. Rather than restructure the fragment (explicitly out of
#     scope), the consumer asserts the merged parent attachment list is
#     duplicate-free and fails evaluation loudly with the resolution
#     options (.tmp/g1-remediation-notes.md Phase 2 TODO, discharged
#     here). A companion guard covers the OTHER merge axis (G2 finding 3):
#     the network-unit KEYSPACE, where `// tapJoins` REPLACES rather than
#     merges — a pre-merge assertion rejects any fragment-contributed key
#     invading the adapter's reserved 40- lane, loud on collision, silent
#     on a clean merge;
#   - supports DELEGATING parent-VLAN emission
#     (microvm-host.emitParentVlanAttachments, default true) for co-hosted
#     mixed fleets: when container-host and microvm-host attach the SAME
#     VLAN to the same parent on one host, the fragment's ++ accumulation
#     duplicates the merged attachment list and the collision guard fires
#     (predicted in .tmp/phase2-notes.md §seam item 5; unavoidable for any
#     mixed fleet whose VLANs serve both backends). Setting the flag to
#     false arranges the guard's sanctioned "exactly-one-adapter parent
#     emission" resolution; parentCoverageAssertions below then fails
#     loudly if the delegation leaves any roster VLAN unattached;
#   - emits seed/tmpfiles + agenix rules FROM THE CONTRACT exactly as
#     container-host does: rendered age.identityPaths via
#     guest-contract.agenix-tmpfiles-rules, the triple-fold composition
#     (varLib `d` rules ++ agenix `C` rules ++ state-file `C` seeds), the
#     rendered-machineId-with-md5-fallback state seeding (pkg-free-contract
#     exceptions mirrored verbatim from container-host), plus the
#     D4 journald harvest symlink rules and the machine-id policy sync
#     guard;
#   - surfaces host-side state under /var/lib/microvms CONSISTENTLY with
#     modules/impermanence without forking its semantics: upstream's own
#     10-microvm tmpfiles settings create the stateDir root and each
#     per-guest directory (plus share source dirs and a boot gcroot), and
#     modules/impermanence persists /var/lib/microvms whenever
#     lib/microvm's is-microvm-host predicate fires — which this adapter's
#     vms fold guarantees. This module therefore adds NO competing stateDir
#     rules. Caveat for the D4-unification phase: impermanence's legacy
#     `microvm-state-dirs` also persists /var/lib/<md5(vmname)> — the
#     withdrawn legacy whole-/var/lib-share layout; the parity design
#     keys state under /var/lib/<hostname>/ like containers, so those
#     legacy dirs stay unused-but-persisted until the D4 alignment lands.
#
# DECISION D3 (cachix substituter): DROPPED. The legacy module pinned
# microvm.cachix.org as a substituter; nothing in the evidence base shows
# rebuild pain justifying the extra supply-chain surface, and the plan
# defaults to dropping it. Revisit with data, if ever.
#
# DECISION D5 (ephemeral semantics): deferred, parity-first. Upstream
# gives microvm guests a tmpfs root by default (microvm/mounts.nix), so a
# guest starts pristine every boot and persists only through the parity
# virtiofs shares — the closest structural analogue of the container
# backend's `ephemeral = true` today, with no extra configuration here.
#
# PREMISES on the hosting system: networkd is enabled and the shared
# uplink unit "10-wired" exists (the repo idiom: import the
# systemd-networkd module — dragonite does; unlike the standalone legacy
# module, this adapter deliberately does NOT import modules/systemd-networkd
# itself, to avoid dragging blocky/resolved side-effects onto hosts that
# manage networking differently; an eval assertion guards the premise).
{
  config,
  lib,
  pkgs,
  self,
  ...
}:
let
  inherit (self.lib) guest-contract;
  inherit (self.lib.microvm) tap-id-of;

  # The host-declared roster of guests run as microvm.nix VMs here.
  guestNames = config.microvm-host.guests;

  # Party members drawn from the shared inventory, in inventory declaration
  # order — the same selection shape as container-host (names absent from
  # the inventory are skipped, mirroring its preserved behaviour).
  partyCommonConfigs = builtins.filter (x: builtins.elem x.hostname guestNames) (
    builtins.attrValues self.common.config.hosts
  );

  # Roster names that failed resolution against the inventory, in roster
  # order (G2 finding 2). The downstream folds iterate the RESOLVED party,
  # so the skip itself is unchanged — but a plain skip hid typos forever.
  # Surface them through config.warnings instead, keeping success-path
  # behaviour intact (see rosterDriftWarnings below).
  inventoryHostNames = builtins.attrNames self.common.config.hosts;

  unresolvedGuestNames = lib.unique (
    builtins.filter (name: !(builtins.elem name inventoryHostNames)) guestNames
  );

  # Surfacing mechanism (G2 finding 2): routed through the MODULE SYSTEM's
  # native `config.warnings` channel rather than a raw lib.warn — this pin's
  # toplevel consumer (lib.assertMS.checkAssertWarn) forces EVERY element
  # of config.assertions (`filter (x: !x.assertion)`), so borrowing the
  # assertions list for carriers would crash eval on anything but well-formed
  # assertion records (caught empirically by the fire test). The warnings
  # channel prints each entry via showWarnings exactly when the toplevel
  # derivation is constructed — silent on a clean roster (empty list,
  # nothing forced), actionable on drift, deduplicated per unique message.
  rosterDriftWarnings = lib.optionals (unresolvedGuestNames != [ ]) [
    "microvm-host: roster guest name(s) ${builtins.toJSON unresolvedGuestNames} were NOT FOUND in the shared inventory and will be SKIPPED (no microvm.vms entry, no network/state rules for them). Spell-check against the hostnames in common/config.nix (the `hosts` attrset; each roster entry must equal one entry's `hostname` value)."
  ];

  party = builtins.map (
    x:
    let
      # `or null` (NOT `inherit (x) vlan`): inventory entries without a
      # vlan must degrade gracefully — the G1 remediation notes steer
      # VLAN-less-guest consumers at non-networking accessors, and
      # container-host's bare inherit would crash eval for such a roster
      # name. Null-vlan guests are filtered out of the VLAN fold below and
      # get no tap attachment (documented Phase 3 wiring decision).
      vlan = x.vlan or null;
    in
    {
      name = x.hostname;
      inherit vlan;
    }
  ) partyCommonConfigs;

  # All declared VMs. Kept as the fold basis for the tmpfile folds below,
  # mirroring container-host's `containerHostnames` (attrNames ordering).
  vmHostnames = builtins.attrNames config.microvm.vms;

  # A VM's own evaluated config, honouring the or-null guards: the vms
  # `config` option may legally be null (flake-based/evaluatedConfig-based
  # entries exist upstream); only adapter-synthesised entries are
  # guaranteed non-null. Same defensive shape as container-host's
  # containerConfig, with an explicit null branch instead of attrset
  # chaining (a mid-chain `or` cannot guard an intervening null).
  vmEval = name: config.microvm.vms.${name}.config;
  vmConfig =
    name:
    let
      evaluated = vmEval name;
    in
    if evaluated == null then { } else evaluated.config;

  # ---------------------------------------------------------------------------
  # Per-guest memory sizing
  #
  # The inventory carries an optional per-guest `memoryMb` hint (Phase 3);
  # consuming hosts feed it through memOverrides (dragonite derives the
  # overrides from the inventory), and sizing falls back to defaultMem per
  # guest. Feeds upstream's `microvm.mem` (megabytes) in the vms fold.
  # ---------------------------------------------------------------------------

  sizeOf = name: config.microvm-host.memOverrides.${name} or config.microvm-host.defaultMem;

  # ---------------------------------------------------------------------------
  # Cap-vs-size reconciliation (G2 finding 1)
  #
  # The sizing seam can place a guest's qemu RAM allocation ABOVE the
  # numeric container.memoryMax cap that the SAME guest's inventory entry
  # declares: the payload would then run in a cgroup hard-capped below its
  # allocated RAM (guaranteed OOM-kill under load). Reconcile loudly at
  # eval instead of discovering it in production: parse caps of the
  # "<digits><G|M>" shape (the systemd size-suffix vocabulary this repo
  # uses; G expands to 1024 MiB) into MiB and assert effective size <= cap
  # for every roster guest declaring BOTH. Absent or unparsable caps
  # (weezing-style deliberately-unlimited guests declare none; odd shapes
  # are not guessed) SKIP the reconciliation for that guest rather than
  # failing blindly.
  # ---------------------------------------------------------------------------

  cap-mb-of =
    name:
    let
      raw = (self.common.config.hosts.${name}.container or { }).memoryMax or null;
      parsed = if raw == null then null else builtins.match "^([0-9]+)([GM])$" raw;
      # Integer parsing WITHOUT builtins.parseInt / builtins.fromString —
      # BOTH ABSENT at this nix combo (verified empirically via `builtins ?`
      # probes, like lib.disjointList): fold characters through a literal
      # digit table instead. The regex above guarantees [0-9]+ characters,
      # so the lookup is total for every value reaching it.
      digit-value = {
        "0" = 0;
        "1" = 1;
        "2" = 2;
        "3" = 3;
        "4" = 4;
        "5" = 5;
        "6" = 6;
        "7" = 7;
        "8" = 8;
        "9" = 9;
      };
      digits-to-int = ds: builtins.foldl' (acc: c: acc * 10 + digit-value.${c}) 0 ds;
    in
    if parsed == null then
      null
    else
      (digits-to-int (lib.stringToCharacters (builtins.head parsed)))
      * (if builtins.elemAt parsed 1 == "G" then 1024 else 1);

  sizingReconciliationAssertions = builtins.map (
    pokemon:
    let
      inherit (pokemon) name;
      effective = sizeOf name;
      capMb = cap-mb-of name;
    in
    {
      assertion = capMb == null || effective <= capMb;
      message = "microvm-host: guest '${name}' is sized at ${builtins.toString effective} MiB (microvm.mem, from memOverrides/defaultMem), which EXCEEDS its inventory container.memoryMax cap of ${builtins.toString capMb} MiB — the qemu payload would run in a cgroup hard-capped below its allocated RAM (guaranteed OOM-kill). Raise or remove the cap in common/config.nix, or lower memoryMb/memOverrides (or defaultMem) deliberately.";
    }
  ) party;

  # ---------------------------------------------------------------------------
  # State seeding (mirrors container-host's pkg-free-contract exceptions
  # verbatim: machine-id content must be a store path for tmpfiles `C` to
  # copy from, and the RENDERED systemd.machineId is honoured with an
  # md5(name) fallback so a future guest override cannot desync seeding).
  # ---------------------------------------------------------------------------

  stateFilesFor =
    name:
    let
      cfg = vmConfig name;
      machineId = cfg.systemd.machineId or (builtins.hashString "md5" name);
      hasSshKeys = (self.common.config.hosts.${name}.publicHostKey or null) != null;
    in
    {
      machineId = {
        path = "etc/machine-id";
        mode = "0644";
        content = pkgs.writeText "machine-id-${name}" "${machineId}\n";
      };
    }
    // lib.optionalAttrs hasSshKeys {
      sshHostKey = {
        path = "etc/ssh/ssh_host_ed25519_key";
        mode = "0600";
        content = null;
      };
      sshHostKeyPub = {
        path = "etc/ssh/ssh_host_ed25519_key.pub";
        mode = "0644";
        content = null;
      };
    };

  # Seed the store-backed state files on the host (`C` copies only when
  # absent, so on-disk rotations survive rebuilds). Folded over
  # vmHostnames exactly as container-host folds stateFileRules over
  # containerHostnames.
  stateFileRules = lib.concatLists (
    lib.map (
      name:
      lib.mapAttrsToList (_n: f: "C /var/lib/${name}/${f.path} ${f.mode} root root - - ${f.content}") (
        lib.filterAttrs (_n: f: f.content != null) (stateFilesFor name)
      )
    ) vmHostnames
  );

  # ---------------------------------------------------------------------------
  # Bind-mount host paths → tmpfiles `d` directory rules
  #
  # Same reconstruction as container-host (inventory-declared mounts ∪
  # contract.bind-mounts-for, minus state host paths; /dev//run excluded),
  # folded over partyCommonConfigs. The ordering-invariant discussion
  # lives in modules/container-host/default.nix (finding 3): Nix iterates
  # attrset keys sorted, the roster is declared alphabetically, so the
  # rendered sequence is construction-order independent today; any change
  # to roster or inventory order must revisit it deliberately with a
  # rendered-output diff.
  # ---------------------------------------------------------------------------

  bindMountHostPaths =
    builtins.filter
      (path: builtins.isString path && !(lib.hasPrefix "/dev/" path || lib.hasPrefix "/run/" path))
      (
        lib.unique (
          lib.concatLists (
            lib.map (
              entry:
              let
                name = entry.hostname;
              in
              builtins.filter (path: !(builtins.elem path (guest-contract.state-host-paths name))) (
                lib.mapAttrsToList (_mountName: mountCfg: mountCfg.hostPath) (
                  (entry.container.bindMounts or { }) // guest-contract.bind-mounts-for name
                )
              )
            ) partyCommonConfigs
          )
        )
      );

  varLibRules = builtins.map (path: "d ${path} 0755 root root - -") bindMountHostPaths;

  # ---------------------------------------------------------------------------
  # Agenix identity seeding + journald harvest symlinks
  #
  # CRITICAL (.tmp/phase1a-notes.md): feed each guest's RENDERED
  # age.identityPaths to guest-contract.agenix-tmpfiles-rules (guest-side
  # modules merge extra identities); the primary-only
  # agenix-identity-rules is NOT equivalent. The journald symlink mirrors
  # the recovered legacy host rule via the contract's new additive helper;
  # D4 hostname keying for the harvest dir, rendered machine id for the
  # inner per-machine journal directory (md5 fallback, same discipline as
  # stateFilesFor).
  # ---------------------------------------------------------------------------

  agenixRules = lib.concatLists (
    lib.map (
      # `or [ ]` guards the whole selection chain: adapter-synthesised
      # entries always carry age.identityPaths, but a MANUALLY declared
      # flake-based vms entry (config = null → vmConfig = { }) must not
      # crash the fold — it simply contributes no rules here (flake-managed
      # identities are that entry's own concern; out of this adapter's
      # roster contract).
      name:
      let
        paths = (vmConfig name).age.identityPaths or [ ];
      in
      guest-contract.agenix-tmpfiles-rules name paths
    ) vmHostnames
  );

  journaldRules = lib.map (
    name:
    let
      cfg = vmConfig name;
      machineId = cfg.systemd.machineId or (builtins.hashString "md5" name);
    in
    guest-contract.journald-symlink-rule name machineId
  ) vmHostnames;

  # ---------------------------------------------------------------------------
  # VLAN/bridge network intent for the hosted fleet — same derivation as
  # container-host (inventory networks filtered by the roster's VLAN
  # memberships). Unlike container-host this filters null-vlan guests OUT
  # explicitly first: guest-contract.iface-intent rejects null-VLAN
  # callers by design, and the G1 remediation notes steer VLAN-less-guest
  # consumers at non-networking accessors (here: the raw inventory entry).
  # ---------------------------------------------------------------------------

  rosterVlanNames = lib.unique (lib.filter (v: v != null) (map (x: x.vlan) party));

  partyVlans = builtins.filter (x: builtins.elem x.name rosterVlanNames) self.common.config.networks;

  vlans = builtins.map (x: {
    inherit (x) name vlan-tag;
    bridge = "br-${x.name}";
  }) partyVlans;

  # Shared VLAN/bridge netdef emitter — the SINGLE definition site
  # (modules/container-host/vlan-bridges.nix). Read its consumption
  # contract before ever arranging a third adapter.
  vlanBridgeNetDefs = import ../container-host/vlan-bridges.nix { inherit lib; };

  # Parent uplink unit name. Matches container-host's default deliberately
  # (one shared emission point on "10-wired", the systemd-networkd module's
  # uplink unit); the collision guard below turns any cross-adapter
  # duplication into a loud eval failure instead of a silently doubled
  # attachment list.
  parentUnit = "10-wired";

  # ---------------------------------------------------------------------------
  # Multi-adapter collision guard (discharges the G1 remediation TODO)
  #
  # The fragment ACCUMULATES parent attachments via ++, so two adapters
  # emitting the SAME parent unit for the SAME VLAN duplicate entries.
  # Inspecting the MERGED rendered attachment list catches every flavour
  # of the collision (cross-adapter duplication, adapter-plus-manual
  # declaration, internal duplication) without the fragment needing to
  # know about its consumers. Also guards the uplink premise: if VLANs
  # are emitted but no parent unit exists at all, the fleet would come up
  # unattached — fail loudly naming the remedy.
  # ---------------------------------------------------------------------------

  parentAttachmentVlans = config.systemd.network.networks.${parentUnit}.vlan or [ ];

  duplicatedParentVlans = lib.filter (
    v: builtins.length (lib.filter (x: x == v) parentAttachmentVlans) > 1
  ) (lib.unique parentAttachmentVlans);

  # G2 finding 3 guard data: BIND the fragment's network contribution ONCE
  # (mkVlanNetworks is pure — the value is shared with the merge site in
  # config below, so there is a single evaluation), then harvest any key it
  # places in the 40- lane reserved for tap joins. The merged assignment
  # uses `//`, which REPLACES on overlap instead of erroring: a future
  # fragment revision reaching into 40- would silently evict a tap join
  # (and vice versa). Fail loudly instead — silent on a clean merge, since
  # an assertion's message thunk is only formatted when the assertion is
  # false. With parent emission DELEGATED (emitParentVlanAttachments =
  # false) the parent unit key is stripped from the bound set before it
  # reaches the merge site; the 40- lane harvest is unaffected either way
  # (the only removed key is the parent, 10- lane).
  fragmentNetworksFull = vlanBridgeNetDefs.mkVlanNetworks vlans parentUnit;

  fragmentNetworks =
    if config.microvm-host.emitParentVlanAttachments then
      fragmentNetworksFull
    else
      builtins.removeAttrs fragmentNetworksFull [ parentUnit ];

  tapLaneCollisions = builtins.filter (key: lib.hasPrefix "40-" key) (
    builtins.attrNames fragmentNetworks
  );

  collisionAssertions = [
    {
      assertion = duplicatedParentVlans == [ ];
      message = "microvm-host: the '${parentUnit}' parent unit's vlan attachment list contains duplicates (${builtins.toJSON duplicatedParentVlans}). The shared vlan-bridges fragment ACCUMULATES attachments via ++ (see its consumption contract header): when container-host and microvm-host are co-hosted and both attach the same VLAN to the same parent, entries duplicate. Resolve DELIBERATELY: pass a distinct parent unit name to one adapter, or arrange exactly-one-adapter parent emission (plan §3 network-hoisting invariant; .tmp/g1-remediation-notes.md Phase 2 TODO).";
    }
    {
      assertion = vlans == [ ] || parentAttachmentVlans != [ ];
      message = "microvm-host: VLAN netdefs were emitted for the roster but the '${parentUnit}' uplink unit carries no attachment — the host system has no networkd uplink matching '${parentUnit}'. Import the systemd-networkd module (the repo idiom) or rename parentUnit to the host's actual uplink unit deliberately.";
    }
    {
      assertion = tapLaneCollisions == [ ];
      message = "microvm-host: the shared vlan-bridges fragment contributed networkd unit key(s) ${builtins.toJSON tapLaneCollisions} invading the 40- lane RESERVED for microvm-host tap joins. The merged assignment is `fragmentNetworks // tapJoins` — // REPLACES on key overlap instead of merging, so the clash would silently evict either def (a lost tap join). Lane reservation: the fragment owns 00-/10-/20-/30-; microvm-host's tap joins own 40-. Relane the offending fragment unit out of 40- deliberately (see modules/container-host/vlan-bridges.nix consumption contract); never lean on // ordering to conceal a collision.";
    }
  ];

  # Coverage guard for DELEGATED parent emission (emitParentVlanAttachments
  # = false): every VLAN this adapter's roster needs must ALREADY be attached
  # to the MERGED parent uplink by the owning emitter (on dragonite:
  # container-host, imported unconditionally). Otherwise a guest would come
  # up network-less with no other loud signal. Missing VLANs are named with
  # the affected roster guests.
  unattachedRosterVlans = lib.subtractLists parentAttachmentVlans rosterVlanNames;

  vlanRosterGuests = vlan: builtins.map (x: x.name) (builtins.filter (x: x.vlan == vlan) party);

  parentCoverageAssertions = lib.optionals (!config.microvm-host.emitParentVlanAttachments) [
    {
      assertion = unattachedRosterVlans == [ ];
      message = "microvm-host: parent-VLAN emission is DELEGATED (emitParentVlanAttachments = false) but the merged '${parentUnit}' uplink attachment list is missing VLAN(s) this adapter's roster needs: ${
        builtins.concatStringsSep ", " (
          builtins.map (v: "'${v}' (guests: ${builtins.toJSON (vlanRosterGuests v)})") unattachedRosterVlans
        )
      }. Enable emitParentVlanAttachments here, or make the owning emitter cover them — the collision guard's 'exactly-one-adapter parent emission' resolution must still COVER every VLAN in use (plan §3 hoisting invariant).";
    }
  ];

  # ---------------------------------------------------------------------------
  # Tap → bridge attachment for the hosted fleet
  #
  # One networkd unit per VLAN-backed guest joining its tap (named by
  # lib/microvm's single-source tap-id-of, created by the upstream
  # microvm-tap-interfaces@ unit before microvm@ starts) to br-<vlan>.
  # networkd reacts to the tap's appearance event-driven, so creation
  # order versus this static unit is irrelevant. Numbering: the shared
  # fragment owns 00-/10-/20-/30- prefixes; 40- is this adapter's lane for
  # backend-specific attachments (the reservation is ENFORCED by the
  # tapLaneCollisions assertion in the collision-guard section above, not
  # merely by convention). Guests WITHOUT a VLAN inventory entry get
  # no automatic attachment — deliberate: their connectivity is a Phase 3
  # wiring decision, not something to guess.
  # ---------------------------------------------------------------------------

  tapJoins = builtins.foldl' (
    acc: pokemon:
    lib.recursiveUpdate acc (
      lib.optionalAttrs (pokemon.vlan != null) {
        "40-${pokemon.name}" = {
          matchConfig.Name = tap-id-of pokemon.name;
          networkConfig.Bridge = "br-${pokemon.vlan}";
        };
      }
    )
  ) { } party;

  # ---------------------------------------------------------------------------
  # Per-VM resource limits
  #
  # Inventory container limits ({ cpuQuota, memoryMax }) are backend-
  # agnostic facts (plan §4 Should-tier neutral naming); the qemu payload
  # runs inside the microvm@<name>.service cgroup just as the nspawn
  # payload runs inside container@<name>.service, so the SAME contract
  # rename applies — with the unit key re-targeted here (the contract's
  # aggregate helper is container@-specific by design; this adapter uses
  # its per-guest primitive and remaps the key, keeping one source of
  # truth for the rename table itself).
  # ---------------------------------------------------------------------------

  # Iterated over the RESOLVED party (roster ∩ inventory), never the raw
  # roster: unknown roster names are silently skipped everywhere else in
  # this adapter (container-host parity), and guest-contract.entry-of
  # throws on them — folding over the raw roster would turn the documented
  # skip into an eval crash here.
  microvmServiceLimits = builtins.foldl' (
    acc: pokemon:
    let
      fragment = guest-contract.limit-properties-of pokemon.name;
    in
    lib.recursiveUpdate acc (
      lib.optionalAttrs (fragment != { }) { "microvm@${pokemon.name}" = fragment; }
    )
  ) { } party;

  # ---------------------------------------------------------------------------
  # Machine-id policy sync guard (mirrors container-host's G1 remediation
  # 2 guard, re-targeted at the nested vms evals)
  # ---------------------------------------------------------------------------

  machineIdSyncAssertions = builtins.map (
    pokemon:
    let
      inherit (pokemon) name;
      cfg = vmConfig name;
      rendered = cfg.systemd.machineId or null;
      renderedText = if rendered == null then "<unset>" else rendered;
      contracted = guest-contract.machine-id-of name;
    in
    {
      assertion = rendered == contracted;
      message = "microvm-host: guest '${name}' renders systemd.machineId = ${renderedText}, which DISAGREES with the guest contract's machine-id-of '${contracted}'. The contract derives /agenix/<id>/ paths and state host paths from machine-id-of, while the guest wrapper feeds microvm.machineId from the rendered value and host seeding honours it; a guest overriding systemd.machineId desyncs the two. Remove the override, or migrate host seeding to the rendered id deliberately (see .tmp/phase1b-notes.md caveat 1).";
    }
  ) party;

  # ---------------------------------------------------------------------------
  # Upstream launch-ordering contract guard (the recovered-ordering duty)
  #
  # The legacy module hand-rolled microvm@<n> sequencing after the
  # tap/macvtap/pci/virtiofsd template units; at the current pin upstream
  # itself provides that (microvm@ requires+wants all five prerequisites,
  # install-microvm-<name> materialises the runner/scripts first, and
  # autostart membership drives microvms.target). Rather than duplicate
  # the ordering definitions, VERIFY them per roster guest: a pin bump or
  # config drift that drops any link fails eval loudly naming the gap.
  # ---------------------------------------------------------------------------

  prereqUnits = [
    "microvm-tap-interfaces@%i.service"
    "microvm-macvtap-interfaces@%i.service"
    "microvm-pci-devices@%i.service"
    "microvm-virtiofsd@%i.service"
    "microvm-set-booted@%i.service"
  ];

  # Iterated over the resolved party (roster ∩ inventory) so unknown roster
  # names keep their documented silent skip instead of tripping the guard.
  orderingAssertions = builtins.map (
    pokemon:
    let
      inherit (pokemon) name;
      inherit (config.systemd) services;
      installUnit = "install-microvm-${name}";
      template = services."microvm@" or null;
      missingInstall = !(builtins.elem installUnit (builtins.attrNames services));
      templateMissing = template == null;
      notAutostarted = !(builtins.elem name config.microvm.autostart);
      notAfter =
        if templateMissing then [ ] else builtins.filter (u: !(builtins.elem u template.after)) prereqUnits;
      notRequires =
        if templateMissing then
          [ ]
        else
          builtins.filter (u: !(builtins.elem u template.requires)) prereqUnits;
      problems =
        (lib.optionals missingInstall [ "missing install unit '${installUnit}'" ])
        ++ (lib.optionals templateMissing [ "upstream microvm@ template unit not declared" ])
        ++ (lib.optionals notAutostarted [ "guest missing from microvm.autostart" ])
        ++ (lib.optionals (notAfter != [ ]) [ "microvm@ not after: ${builtins.toJSON notAfter}" ])
        ++ (lib.optionals (notRequires != [ ]) [
          "microvm@ does not require: ${builtins.toJSON notRequires}"
        ]);
    in
    {
      assertion = problems == [ ];
      message = "microvm-host: upstream launch-ordering contract BROKEN for guest '${name}': ${builtins.concatStringsSep "; " problems}. The adapter relies on the pinned microvm.nix host module for microvm@ sequencing (recovered legacy ordering duty); do not proceed on a bumped pin without re-verifying — see modules/microvm-host/default.nix header.";
    }
  ) party;
in
{
  # The pinned upstream host module (microvm.nix input; resolved through
  # the flake's input registry — never a hardcoded store path). Brings the
  # microvm.vms / microvm.host.* option surface, the microvm@<name>
  # service family with its built-in launch ordering, the 10-microvm
  # tmpfiles settings and the microvm management CLI. The surviving
  # options/modules/microvm-host fragment (microvm.macvlans) is
  # deliberately NOT imported: it belongs to the withdrawn macvtap-on-
  # VLAN-netdev design, retired in favour of taps on existing bridges.
  # NB: module-level `imports`, NOT inside config — an imports key under
  # config is looked up as an option and fails eval (caught by the G2
  # synthetic harness on the first run).
  imports = [ self.inputs.microvm.nixosModules.host ];

  options.microvm-host = {
    guests = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = ''
        Names of guests this host runs as microvm.nix qemu VMs. Drawn from
        the shared inventory (common/config.nix) `hosts` attribute set; the
        roster drives the microvm.vms.<name> fold, state seeding tmpfiles
        rules, agenix identity rules, journald harvest symlinks, resource
        limits and the VLAN/bridge + tap networkd defs. Names absent from
        the inventory are skipped (mirroring container-host's preserved
        behaviour) — and, diverging deliberately, no longer vanish
        anonymously: eval surfaces a warning listing the unresolved names
        and directing the reader to spell-check against the hostnames in
        common/config.nix (success-path behaviour unchanged). This roster
        option IS the wiring seam consumed by inventory-driven selection
        (landed in Phase 3): hosts/dragonite/containers.nix derives each
        adapter's roster from the guests' `backend` declarations and hosts
        the exactly-one-backend partition assertions.
      '';
    };

    defaultMem = lib.mkOption {
      type = lib.types.ints.positive;
      default = 512;
      description = ''
        Fallback memory size in megabytes for roster guests (feeds
        upstream's microvm.mem; the old memSlotsMB vocabulary does not
        exist at this microvm.nix pin). Mirrors the upstream default so
        unspecified guests behave stock; per-guest overrides and, in
        Phase 3, the inventory's memoryMb take precedence. Ballooning
        (microvm.balloon) is the pressure-relief lever if the fleet grows
        past dragonite's RAM comfort (plan §8 risk row).
      '';
    };

    memOverrides = lib.mkOption {
      type = lib.types.attrsOf lib.types.ints.positive;
      default = { };
      description = ''
        Per-guest memory size in megabytes, keyed by guest name; wins over
        defaultMem. Feeding seat for the shared inventory's per-guest
        `memoryMb` hints: consuming hosts (dragonite) translate their
        microvm-roster entries' memoryMb declarations into this option.
        Eval-time reconciliation against each guest's container.memoryMax
        cap lives in sizingReconciliationAssertions.
      '';
    };

    emitParentVlanAttachments = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Whether this adapter contributes VLAN attachments to the shared
        parent uplink unit (default "10-wired"). The shared vlan-bridges
        fragment ACCUMULATES parent attachments via ++ per invocation, so
        on a mixed-fleet host where container-host AND microvm-host both
        attach the same VLAN to the same parent, the merged attachment
        list duplicates and the collision guard fails eval loudly (the
        Phase-2 handoff predicted exactly this at Task 3.1). Setting this
        to false arranges the guard's sanctioned
        "exactly-one-adapter parent emission" resolution: the OTHER
        adapter (or a manual declaration) owns the parent attachments and
        this adapter emits only netdefs, VLAN-bridge joins and its 40-
        lane tap joins. parentCoverageAssertions then fails loudly if the
        delegation leaves any roster VLAN unattached on the merged
        uplink. Consumers wire this deliberately — dragonite sets it to
        false and delegates parent emission to container-host.
      '';
    };
  };

  config = {
    # G2 finding 1 resolution: sizingReconciliationAssertions fails eval
    # loudly when a guest's effective microvm.mem exceeds a declared
    # container.memoryMax cap (see the cap-mb-of block above).
    # parentCoverageAssertions polices delegated parent-VLAN emission
    # (see the coverage-guard block above).
    assertions =
      machineIdSyncAssertions
      ++ collisionAssertions
      ++ orderingAssertions
      ++ sizingReconciliationAssertions
      ++ parentCoverageAssertions;

    # Roster-resolution drift surfacing (G2 finding 2): see the guard-data
    # comments above; this option is the module-system's native warning
    # channel, printed when the toplevel derivation is built.
    warnings = rosterDriftWarnings;

    # Upstream places guest processes in group kvm; NixOS does not
    # guarantee that group exists outside libvirtd-style setups, so
    # declare it defensively (merge-safe where it already exists).
    users.groups.kvm = { };

    systemd = {
      # Composition order mirrors container-host's historical triple fold
      # (varLib `d` rules ++ agenix `C` rules ++ state-file `C` seeds),
      # with the D4 journald harvest symlinks appended: they touch a
      # disjoint tree (/var/log/journal) and postdate the legacy
      # agenix-only composition, so appending is the honest extension
      # point. Upstream's own 10-microvm tmpfiles SETTINGS (stateDir
      # roots, share source dirs, boot gcroots) complement these rules
      # via a different mechanism and are not duplicated here.
      tmpfiles.rules = varLibRules ++ agenixRules ++ stateFileRules ++ journaldRules;

      services = microvmServiceLimits;

      network = {
        netdevs = vlanBridgeNetDefs.mkVlanNetDefs vlans;
        # Shared fragment output, PLUS this adapter's tap-to-bridge
        # join units (40- series; see tapJoins above). Key-space overlap
        # between the two operands is rejected up-front by the
        # tapLaneCollisions guard in collisionAssertions, so the `//`
        # here only ever sees disjoint keys.
        networks = fragmentNetworks // tapJoins;
      };
    };

    # The declarative vms fold: roster ∩ inventory → microvm.vms.<name>.
    # Shape parallels container-host's containers fold one-for-one (same
    # parity knobs: autoStart-equivalent, identity injection, host-dir
    # import, nixpkgs.config parity), with the microvm-specific bits:
    # per-guest sizing, the guest wrapper import, and specialArgs.
    microvm.vms = builtins.foldl' (
      acc: pokemon:
      lib.recursiveUpdate acc {
        "${pokemon.name}" = {
          # Structured-module shape for the nested eval (mirrors the
          # upstream host module's own extraConfig precedent): the value
          # of vms.<name>.config lands in eval-config's MODULES list, and
          # a RAW attrset there is config-shorthand (its non-reserved keys
          # are looked up as options) — so `imports` must sit at the
          # module's top level beside `config`, never inside it. Caught
          # by the G2 synthetic harness on the first run.
          # Upstream eval-configs this module list with the microvm guest
          # module PREPENDED automatically (nixos-modules/microvm), so the
          # guest wrapper never imports it itself.
          config = _: {
            imports = [
              # The guest's host configuration directory (same re-based
              # path arithmetic as container-host's synthesis: the adapter
              # sits under modules/, guests under hosts/).
              ../../hosts/${pokemon.name}
              ../microvm-guest
            ];
            config = {
              nixpkgs.config = {
                allowUnfree = lib.mkForce true;
                cudaSupport = true;
              };
              age = {
                identityPaths = [
                  (guest-contract.agenix-identity-path pokemon.name)
                ];
              };
              microvm.mem = sizeOf pokemon.name;
            };
          };
          specialArgs = {
            inherit self;
          };
          # Fresh nixpkgs instantiation per guest (upstream's documented
          # null semantics): with the default (host pkgs inherited),
          # eval-config REJECTS any guest-side nixpkgs.config definition
          # ("externally created instance" assertion — caught by the G2
          # harness), which would forfeit the allowUnfree/cudaSupport
          # parity knobs the container-host synthesis sets. Instantiating
          # from the same nixpkgs PIN (nixpkgs option defaults to the host
          # pkgs.path) keeps provenance identical; cost is a per-guest nixpkgs
          # eval. System inference falls back to the host's platform.
          pkgs = null;
          autostart = true;
        };
      }
    ) { } party;
  };
}
