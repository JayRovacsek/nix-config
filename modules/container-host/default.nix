# Container host adapter — the host-side half of the container backend.
#
# Phase 1b of the guest backend abstraction plan (§3, Task 1.4): ABSORBS ALL
# host orchestration previously inlined in hosts/dragonite/containers.nix:
#
#   - per-guest container declarations (autoStart, ephemeral, privateNetwork,
#     MAC/bridge attachment, inventory limits stripped off the container eval
#     and folded onto container@<name>.service, bind mounts incl. agenix +
#     state seeding + curated shares, guest config imports),
#   - state seeding tmpfiles rules (bind-mount `d` directories, agenix `C`
#     identity rules, state file `C` seeds), composed in the historical
#     varLibRules ++ agenixRules ++ stateFileRules order,
#   - CPUQuota/MemoryMax overrides on container@<name> units,
#   - stale-veth cleanup ExecStartPre scripts,
#   - VLAN/bridge networkd defs (shared fragment: ./vlan-bridges.nix).
#
# Hosts import this module and wire the guest roster via `container-host.guests`
# (irreducible host-local wiring until Phase 3 makes selection inventory-driven
# via a `backend` flag).
#
# Contract adoption: rendering flows through lib/guest-contract wherever a
# contract function mirrors the former inline logic. Two deliberate local
# exceptions remain, both because the contract is deliberately pkg-free:
#
#   1. stateFilesFor/stateFileRules — machine-id content must be a store path
#      (pkgs.writeText) for tmpfiles `C` to copy from, and the machine id
#      honours the guest's RENDERED systemd.machineId with md5(name) fallback
#      so a future guest override cannot desynchronise host seeding.
#   2. containerVethCleanup — pkgs.writeShellScript / pkgs.iproute2.
#
# Equivalence posture: pure extraction, ZERO behaviour change on the container
# path (Gate G1 evidence: .tmp/phase1b-notes.md). Note the tmpfiles rule list
# ORDER is part of the observable surface; the three folds compose as before.
# The module reads config.containers back (nested container evals) exactly as
# the inline predecessor did — module-system fixed-point evaluation makes this
# safe (see .tmp/phase1a-notes.md for the rendered-identityPaths rationale).
{
  config,
  lib,
  pkgs,
  self,
  ...
}:
let
  inherit (self.lib) guest-contract;

  # The host-declared roster of guests run as nspawn containers here.
  guestNames = config.container-host.guests;

  # Party members drawn from the shared inventory, in inventory declaration
  # order — the exact sequence the pre-extraction inline logic folded over.
  partyCommonConfigs = builtins.filter (x: builtins.elem x.hostname guestNames) (
    builtins.attrValues self.common.config.hosts
  );

  party = builtins.map (x: {
    name = x.hostname;
    inherit (x) macAddress vlan shares;
    container = x.container or { };
  }) partyCommonConfigs;

  # All declared containers (nesting through the containers option keeps the
  # historical attrNames ordering for the tmpfiles folds).
  containerHostnames = builtins.attrNames config.containers;

  # A container's own evaluated config (machine-id, ssh keys, age identities).
  # Nested configs are resolved lazily by the module system's fixed point,
  # exactly as the inline predecessor relied upon.
  containerConfig = name: config.containers.${name}.config or { };

  # ---------------------------------------------------------------------------
  # Per-container state directories
  #
  # Ephemeral containers rebuild /etc from their derivation on every start,
  # so any FHS file that must survive a restart is kept on the host under
  # /var/lib/$HOSTNAME, mirroring the FHS layout, and bind-mounted into the
  # container at its canonical path. Only curated files are mapped - never
  # the container's whole root - and the set is extensible: extend the
  # state files below (or a host's `shares`) to retain further FHS paths.
  #
  # This mirrors the microvm convention in modules/impermanence (per-guest
  # state keyed by machine id); containers use the hostname so the layout
  # stays discoverable.
  # ---------------------------------------------------------------------------

  # FHS files every container retains, as { name -> { path, mode, content } }.
  # The machine-id is the repo standard (md5 of hostname via the
  # systemd.machineId option); the RENDERED value wins so that a guest ever
  # overriding systemd.machineId keeps host seeding in sync (contract note:
  # .tmp/phase1a-notes.md, "machine-id note"). ssh host keys are included
  # when the shared inventory (common/config.nix) declares a publicHostKey
  # for the host; the keypair itself is generated and owned on the host
  # (secrets never live in this repo), so those entries carry no store
  # source (content = null) and are bind-mounted exactly as they exist on
  # disk. Content stays a store-path derivation (pkgs.writeText) because
  # tmpfiles `C` copies FROM a file: see the pkg-free-contract exception note
  # in the module header.
  stateFilesFor =
    name:
    let
      cfg = containerConfig name;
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

  # Seed the store-backed state files on the host. `C` copies from the store
  # only when the path is absent, so on-disk rotations survive rebuilds
  # (same semantics as the agenix identity rules). Entries without a store
  # source (host-managed ssh keys) are skipped.
  stateFileRules = lib.concatLists (
    lib.map (
      name:
      lib.mapAttrsToList (_n: f: "C /var/lib/${name}/${f.path} ${f.mode} root root - - ${f.content}") (
        lib.filterAttrs (_n: f: f.content != null) (stateFilesFor name)
      )
    ) containerHostnames
  );

  # ---------------------------------------------------------------------------
  # Bind-mount host paths → tmpfiles `d` directory rules
  #
  # Reconstructed through the contract (guidance in .tmp/phase1a-notes.md):
  # inventory-declared bind mounts ∪ contract.bind-mounts-for, minus that
  # guest's state host paths. Device nodes and runtime paths (/dev/*, /run/*)
  # are excluded: they already exist on the host, and a tmpfiles `d` rule
  # would chmod live device nodes (breaking access for service users), so
  # only data directories are seeded. Nix iterates attrset keys in sorted
  # order, so the union above is construction-order independent; the G1 diff
  # pins the rendered values to the pre-refactor surface.
  #
  # ORDERING INVARIANT (Gate G1 review, finding 3 — comment-only by
  # evidence): the predecessor iterated sorted attrNames of the bind-mount
  # map; this reconstruction iterates partyCommonConfigs, i.e. inventory
  # DECLARATION order, then per guest the merged mount attrset in sorted
  # key order. The rendered d-rule sequence is nonetheless byte-identical
  # to the predecessor's today, because on this Nix pin attrset iteration
  # is deterministic, the fleet happens to be declared alphabetically
  # (coinciding with sorted attrNames at the guest level), and the intra-
  # guest order derives from sorted ATTRIBUTE names — G1 evidence: the
  # 145-rule tmpfiles array is deep-equal pre/post extraction
  # (.tmp/phase1b-notes.md, .tmp/equiv artefacts).
  #
  # Deliberately NOT wrapped in builtins.sort: tmpfiles rule ORDER is part
  # of the observable surface (see the module header), and the emitted list
  # is demonstrably NOT lexicographically sorted by path (paths are grouped
  # per guest by attribute-name order — see .tmp/g1-baseline-tmpfiles.json,
  # e.g. "d /agenix/…" before "d /srv/downloads"), so an explicit sort
  # would reorder the rendered rules and drift the toplevel drvPath. Any
  # future change to the roster or inventory declaration order must revisit
  # this equivalence deliberately, with a rendered-output diff, not implicitly.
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
  # Agenix identity seeding
  #
  # CRITICAL (.tmp/phase1a-notes.md): agenix identities are NOT
  # inventory-complete. Guest-side modules (modules/ssh, acme, nextcloud,
  # authelia, deluge, ...) merge extra identities beyond the primary one the
  # synthesis below injects, so each guest's RENDERED age.identityPaths must
  # be fed to the contract's exact mirror of the old fold body. Do NOT switch
  # to contract.agenix-identity-rules here: that is primary-only and
  # documented non-equivalent for existing container guests.
  # ---------------------------------------------------------------------------

  agenixRules = lib.concatLists (
    lib.map (
      name: guest-contract.agenix-tmpfiles-rules name (containerConfig name).age.identityPaths
    ) containerHostnames
  );

  # VLAN/bridge network intent for the hosted fleet (derived from the
  # inventory networks list, in its declaration order).
  partyVlans = builtins.filter (
    x: builtins.elem x.name (builtins.map (x: x.vlan) partyCommonConfigs)
  ) self.common.config.networks;

  vlans = builtins.map (x: {
    inherit (x) name vlan-tag;
    bridge = "br-${x.name}";
  }) partyVlans;

  # Shared VLAN/bridge netdef emitter (single definition site; see the
  # consumption contract in ./vlan-bridges.nix before wiring a second adapter
  # on the same host).
  vlanBridgeNetDefs = import ./vlan-bridges.nix { inherit lib; };

  # ---------------------------------------------------------------------------
  # Per-container resource limits
  #
  # The containers module invokes systemd-nspawn with --keep-unit, which
  # disables --property= (systemd-nspawn(1)), so limits cannot be passed as
  # nspawn flags. With --keep-unit the payload runs in the container@<name>
  # service's own cgroup, so cpuQuota/memoryMax declared under a host's
  # `container` config are applied as properties on that unit instead.
  # Aggregation itself is the contract's service-limits-for.
  # ---------------------------------------------------------------------------

  # The rename table the contract applies; mirrored locally ONLY because the
  # container synthesis below needs the inverse (strips these keys from the
  # inventory container config so they never reach the guest eval).
  limitProperties = {
    cpuQuota = "CPUQuota";
    memoryMax = "MemoryMax";
  };

  containerServiceLimits = guest-contract.service-limits-for (builtins.map (x: x.name) party);

  # ---------------------------------------------------------------------------
  # Machine-id policy sync guard (Gate G1 remediation 2)
  #
  # Host seeding mixes TWO sources of the machine id: contract-derived
  # values (guest-contract.machine-id-of → /agenix/<id>/ directory naming,
  # agenix-state-dir, state-host-paths) and the guest's RENDERED
  # systemd.machineId (honoured by stateFilesFor above, with an md5(name)
  # fallback). They agree exactly while guest-base's pin
  # (md5 of hostname) is never overridden — but a silent override would
  # desync the identity directory naming from the machine id actually
  # seeded into the guest (.tmp/phase1b-notes.md caveat 1). Assert
  # equality across the roster so such an override FAILS evaluation loudly
  # (config assertion, not a warning) instead of mounting mismatched state
  # at runtime. Cheap by construction: it reads the same fixed-point
  # nested-config thunks the folds above already force, once per roster
  # guest, with no added recursion depth.
  # ---------------------------------------------------------------------------

  machineIdSyncAssertions = builtins.map (
    pokemon:
    let
      inherit (pokemon) name;
      cfg = containerConfig name;
      rendered = cfg.systemd.machineId or null;
      renderedText = if rendered == null then "<unset>" else rendered;
      contracted = guest-contract.machine-id-of name;
    in
    {
      assertion = rendered == contracted;
      message = "container-host: guest '${name}' renders systemd.machineId = ${renderedText}, which DISAGREES with the guest contract's machine-id-of '${contracted}'. The contract derives /agenix/<id>/ paths and state host paths from machine-id-of, while state seeding honours the rendered id; a guest overriding systemd.machineId desyncs the two. Remove the override, or migrate host seeding to the rendered id deliberately (see .tmp/phase1b-notes.md caveat 1).";
    }
  ) party;

  # Stale-veth cleanup: nixos-containers adds --network-veth when localMacAddress
  # is set, but its own preStart only deletes a stale vb-<name> when
  # hostAddress/localAddress are set (not for our hostBridge+macAddress config).
  # After an unclean stop the veth survives and every restart collides with it
  # ("Failed to add new veth interfaces ... File exists"). Delete it unconditionally
  # before start, replicating the cleanup the upstream gate omits.
  # Package-dependent by nature — stays in the host adapter (contract is pkg-free).
  containerVethCleanup = builtins.foldl' (
    acc: pokemon:
    lib.recursiveUpdate acc {
      "container@${pokemon.name}".serviceConfig.ExecStartPre = lib.mkBefore [
        (pkgs.writeShellScript "container-clean-veth-${pokemon.name}" ''
          ${pkgs.iproute2}/bin/ip link del "vb-${pokemon.name}" 2>/dev/null || true
          ${pkgs.iproute2}/bin/ip link del "ve-${pokemon.name}" 2>/dev/null || true
        '')
      ];
    }
  ) { } party;
in
{
  options.container-host.guests = lib.mkOption {
    type = lib.types.listOf lib.types.str;
    default = [ ];
    description = ''
      Names of guests this host runs as systemd-nspawn containers. Drawn from
      the shared inventory (common/config.nix) `hosts` attribute set; the
      roster drives per-guest container synthesis, state seeding tmpfiles
      rules, container@<name> unit overrides and VLAN/bridge networkd defs.
      Names absent from the inventory are silently skipped (the pre-extraction
      host roster behaved identically). Selection moves to an inventory
      `backend` flag in Phase 3 of the guest backend abstraction plan.
    '';
  };

  config = {
    # G1 remediation 2: fail evaluation loudly if any roster guest's
    # rendered systemd.machineId ever diverges from the contract's
    # machine-id-of value (see the guard definition above).
    assertions = machineIdSyncAssertions;

    # Composition order is part of the observable surface (G1 evidence):
    # three separate folds over the guest set, historical order.
    systemd = {
      tmpfiles.rules = varLibRules ++ agenixRules ++ stateFileRules;

      services = lib.recursiveUpdate containerServiceLimits containerVethCleanup;

      # Shared VLAN/bridge emission; parent attachment unit name defaults to
      # "10-wired" exactly as the inline fold hardcoded it. Pass `parent`
      # explicitly when a second adapter joins this host (see fragment notes).
      network = vlanBridgeNetDefs.mkVlanBridgeDefs { inherit vlans; };
    };

    containers = builtins.foldl' (
      acc: pokemon:
      lib.recursiveUpdate acc {
        "${pokemon.name}" =
          (builtins.removeAttrs pokemon.container (builtins.attrNames limitProperties))
          // {
            autoStart = true;

            ephemeral = true;

            privateNetwork = true;

            localMacAddress = pokemon.macAddress;
            hostBridge = "br-${pokemon.vlan}";

            # Inventory-declared mounts first, then the backend-synthesised
            # mounts (agenix identity dir, state seeds, curated shares) from
            # the contract — same composition as the pre-extraction inline
            # synthesis.
            bindMounts = (pokemon.container.bindMounts or { }) // guest-contract.bind-mounts-for pokemon.name;

            specialArgs = { inherit self; };

            config = _: {
              nixpkgs.config = {
                allowUnfree = lib.mkForce true;
                cudaSupport = true;
              };

              # Guests evaluate with cudaSupport forced on above, so
              # CUDA-flavoured packages flow into their images. Register the
              # repo overlays fixing cuda-sourced build failures (see
              # overlays/default.nix): the opencv entry pins CUDA_CUDA_LIBRARY
              # to the cudart driver stub; the handbrake entry drops a
              # redundant ffmpeg patch that conflicts with 8.1.4; the
              # onnxruntime entry strips an unacceleratable sm_107 target whose
              # FP4 kernels ptxas rejects. nixpkgs.
              # overlays declared in a module are collected into that guest's
              # package set at eval time, so each fix applies inside every
              # guest evaluation regardless of how its pkgset is threaded.
              nixpkgs.overlays = [
                self.overlays.handbrake
                self.overlays.onnxruntime
                self.overlays.opencv
              ];

              age = {
                identityPaths = [
                  (guest-contract.agenix-identity-path pokemon.name)
                ];
              };
              container-guest.stateBindMounts = true;
              # The guest's host configuration directory (relative form was
              # ../${pokemon.name} when this synthesis lived in
              # hosts/dragonite/containers.nix; the adapter sits one level
              # deeper under modules/).
              imports = [ ../../hosts/${pokemon.name} ];
            };
          };
      }
    ) { } party;
  };
}
