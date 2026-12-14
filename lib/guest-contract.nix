# Backend-neutral guest contract.
#
# Pure mappings from the shared inventory (common/config.nix) to the
# per-guest facts that any guest backend (container today, microvm later)
# needs on both the guest side and the hosting side:
#
#   - seed/tmpfiles rules      (machine-id + ssh host key state seeding)
#   - agenix identity rules    (host-side C rules for guest age identities)
#   - share/bind declarations  (agenix identity dir, state files, curated shares)
#   - resource-limit properties (CPUQuota / MemoryMax for the host unit)
#   - interface intent         (MAC-address keyed, backend agnostic)
#
# Every fact here is extracted verbatim from the rendering logic that lived
# inline in hosts/dragonite/containers.nix prior to Phase 1; nothing is
# invented. Consumers MUST adopt these functions rather than duplicating
# per-host logic (see the guest backend abstraction plan, §3).
{ self }:
let
  inherit (self.inputs.nixpkgs) lib;

  # The shared party inventory: hosts.<name> with hostname, macAddress,
  # vlan, shares, container.{cpuQuota,memoryMax,...} and publicHostKey.
  hosts = self.common.config.hosts;

  # The canonical media-library record consulted by the share synthesis
  # (common/config.nix services.media.libraries — sole site for the roots).
  mediaLibraries = self.common.config.services.media.libraries;

  # Last path component, mirroring containers.nix `path-file`.
  path-file = s: lib.last (lib.splitString "/" s);

  # Property renames for the container-unit resource limits, mirroring
  # containers.nix `limitProperties`. The nspawn container runs with
  # --keep-unit, so limits land as properties on container@<name>.service
  # instead of nspawn flags.
  limit-properties = {
    cpuQuota = "CPUQuota";
    memoryMax = "MemoryMax";
  };
in
rec {
  # ---------------------------------------------------------------------------
  # Identity & machine id
  # ---------------------------------------------------------------------------

  # The repo-standard stable machine id policy: md5 of the hostname.
  # modules/guest-base implements this on the guest side; host-side seeding
  # must agree with it. Assumption (documented in .tmp/phase1a-notes.md):
  # no guest overrides systemd.machineId, so the inventory-derived value is
  # identical to the previously rendered guest config value. Enforced at
  # eval time since the Gate G1 remediations: modules/container-host asserts
  # every roster guest's RENDERED systemd.machineId equals machine-id-of,
  # so a silent override fails loudly instead of desyncing the host seeding.
  machine-id-of = name: builtins.hashString "md5" name;

  # Inventory entry for a guest name (throws for unknown names, matching
  # the eager inventory lookups the inline host logic performed).
  entry-of = name: hosts.${name};

  has-public-host-key = name: (hosts.${name}.publicHostKey or null) != null;

  public-host-key-of = name: hosts.${name}.publicHostKey or null;

  # ---------------------------------------------------------------------------
  # State seeding (per-guest state directories on the host)
  # ---------------------------------------------------------------------------

  # FHS state files every guest retains, as { name -> { path, mode,
  # content } }. content is the literal text to seed; null means the file is
  # host-managed (ssh keypairs generated and owned on the host) and must be
  # skipped by tmpfiles seeding. Mirrors containers.nix `stateFilesFor`.
  state-files-for =
    name:
    let
      machine-id = machine-id-of name;
    in
    {
      machineId = {
        path = "etc/machine-id";
        mode = "0644";
        # Exactly the string the guest renders via environment.etc; the
        # hosting backend wraps this in pkgs.writeText "machine-id-<name>".
        content = "${machine-id}\n";
      };
    }
    // lib.optionalAttrs (has-public-host-key name) {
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

  # Host paths of the state files; excluded from `d` directory rules by the
  # consumer since they are files, not directories. Mirrors
  # containers.nix `stateHostPaths`.
  state-host-paths =
    name: lib.mapAttrsToList (_n: f: "/var/lib/${name}/${f.path}") (state-files-for name);

  # tmpfiles `C` lines seeding the store-backed state files. `C` copies
  # from the store only when the path is absent, so on-disk rotations
  # survive rebuilds. Mirrors containers.nix `stateFileRules`.
  seed-rules =
    name:
    lib.concatLists (
      lib.mapAttrsToList (
        _n: f:
        lib.optional (f.content != null) "C /var/lib/${name}/${f.path} ${f.mode} root root - - ${f.content}"
      ) (state-files-for name)
    );

  # ---------------------------------------------------------------------------
  # Agenix identities
  # ---------------------------------------------------------------------------

  # Per-guest PRIMARY age identity path, as injected into each guest's
  # `age.identityPaths` by the container host today.
  agenix-identity-path = name: "/agenix/id-ed25519-${name}-primary";

  # Host-side tmpfiles rules copying a guest's age identities into its
  # per-guest /agenix state directory (keyed by machine id, matching the
  # identity bind-mount host path below). Mirrors the fold body of
  # containers.nix `agenixRules` exactly.
  #
  # IMPORTANT: pass the guest's RENDERED age.identityPaths, not just the
  # primary: guest-side modules (modules/ssh, acme, nextcloud, authelia,
  # deluge, ...) merge additional identities into age.identityPaths, and
  # today's host logic seeds every one of them. A pure-inventory caller
  # cannot see those; see agenix-identity-rules for the inventory-only
  # approximation.
  agenix-tmpfiles-rules =
    name: identityPaths:
    builtins.map (y: "C /agenix/${machine-id-of name}/${path-file y} - - - - ${y}") identityPaths;

  # Inventory-only approximation: the primary identity rule alone. Suitable
  # for NEW backends that own the full identity list; NOT equivalent to
  # today's rendered rules for container guests whose modules add
  # identities. Prefer agenix-tmpfiles-rules with rendered identityPaths.
  agenix-identity-rules = name: agenix-tmpfiles-rules name [ (agenix-identity-path name) ];

  # The host directory backing a guest's /agenix mount.
  agenix-state-dir = name: "/agenix/${machine-id-of name}";

  # ---------------------------------------------------------------------------
  # Shares & bind mounts
  # ---------------------------------------------------------------------------

  # Keys a `shares` inventory entry may carry, on top of its bind `name`:
  # the exact whitelist the pre-extraction containers.nix forwarded
  # (confirmed against 0bd0b2c5^:hosts/dragonite/containers.nix). Anything
  # else fails evaluation loudly instead of being silently dropped or
  # forwarded into the container bindMounts surface (Gate G1 remediation 4).
  share-bind-keys = [
    "hostPath"
    "mountPoint"
    "isReadOnly"
  ];

  # Pure synthesis expanding declared library NAMES into curated share
  # records, looked up in the canonical services.media.libraries record:
  #   { hostPath = <library path>; isReadOnly = false;
  #     mountPoint = <same path>; name = <library name>; }
  #
  # Emission order follows the guest's DECLARED name list — deterministic.
  # The read-write posture is deliberate: the owner-approved media scope
  # mounts these roots writable, so a synthesised share is never read-only;
  # a guest wanting a restricted view should declare an explicit share under
  # a DIFFERENT name (the double-declaration guard in bind-mounts-for
  # refuses the same name twice). Unknown names fail evaluation loudly,
  # listing the available names.
  media-library-shares-for =
    guest: names:
    let
      available = builtins.attrNames mediaLibraries;
      unknown = lib.subtractLists available names;
    in
    assert lib.assertMsg (unknown == [ ])
      "guest-contract.media-library-shares-for: guest '${guest}' declares media-libraries unknown to the canonical record — ${builtins.toJSON unknown}; available names are ${builtins.toJSON available} (services.media.libraries, common/config.nix). Extend that record deliberately before referencing a new library here.";
    builtins.map (
      n:
      let
        library = mediaLibraries.${n};
      in
      {
        hostPath = library.path;
        isReadOnly = false;
        mountPoint = library.path;
        name = n;
      }
    ) names;

  # Backend-neutral bind declarations for a guest: the agenix identity
  # directory, the state files, and the curated inventory shares — all as
  # { hostPath, mountPoint, isReadOnly } keyed by bind name. Mirrors the
  # bindMounts synthesis in containers.nix.
  #
  # Share handling is NARROWED to share-bind-keys above (plus each entry's
  # `name`, consumed as the bind key): an inventory share carrying any other
  # key trips the assertMsg below rather than being dropped or forwarded.
  # Guests whose inventory entry declares NEITHER `mediaLibraries` NOR
  # `shares` contribute only the agenix/state mounts (the `or [ ]` defaults
  # — least surprising for a library helper: every current inventory entry
  # declares shares, empty lists included, so the defaults are presently
  # unreachable; they future-proof non-inventory callers instead of throwing
  # on absent data).
  bind-mounts-for =
    name:
    let
      entry = entry-of name;
      explicitShares = entry.shares or [ ];
      # Synthesised library shares first, then explicit shares — a
      # deterministic merge order. Cosmetic ONLY for the container backend
      # (bind mounts land in an attrset keyed by name, so the outcome is
      # order-independent given the clash guard below), but the contract
      # keeps a STABLE order anyway so fold bodies stay predictable and any
      # future list-consuming adapter renders identically.
      libraryShares = media-library-shares-for name (entry.mediaLibraries or [ ]);
      # Double-declaration guard: a library NAME may not also appear as an
      # explicit share NAME — the canonical services.media.libraries record
      # owns those identities outright.
      clashedNames = lib.intersectLists (builtins.map (s: s.name) libraryShares) (
        builtins.map (s: s.name) explicitShares
      );
    in
    assert lib.assertMsg (clashedNames == [ ])
      "guest-contract.bind-mounts-for: guest '${name}' declares media-libraries clashing with its explicit share names — ${builtins.toJSON clashedNames}. The canonical services.media.libraries record owns those names outright; delete the duplicated explicit share records (or rename the library declaration).";
    {
      agenix = {
        hostPath = agenix-state-dir name;
        mountPoint = "/agenix";
        isReadOnly = false;
      };
    }
    // lib.mapAttrs' (
      _name: f:
      lib.nameValuePair _name {
        hostPath = "/var/lib/${name}/${f.path}";
        mountPoint = "/${f.path}";
        isReadOnly = true;
      }
    ) (state-files-for name)
    // lib.foldl' (
      acc: share:
      let
        unknown = lib.subtractLists ([ "name" ] ++ share-bind-keys) (builtins.attrNames share);
      in
      assert lib.assertMsg (unknown == [ ])
        "guest-contract.bind-mounts-for: guest '${name}' share '${share.name}' declares unsupported inventory key(s) ${builtins.toJSON unknown}; the whitelist is 'name' + ${builtins.toJSON share-bind-keys} (mirrors the pre-extraction containers.nix). Unsupported keys are neither dropped nor forwarded — fix the inventory entry or extend share-bind-keys deliberately.";
      acc
      // {
        "${share.name}" = lib.filterAttrs (key: _: builtins.elem key share-bind-keys) share;
      }
    ) { } (libraryShares ++ explicitShares);

  # Backend-neutral virtiofs share descriptors for a guest: the SAME binds
  # as bind-mounts-for (agenix identity dir, state files, curated inventory
  # shares), re-rendered for the qemu virtiofs backend (plan §7 D2-deferred
  # parity-first posture: mirror the container bind semantics share-for-
  # share instead of introducing a new layout). Each record is shaped for
  # microvm.nix's `microvm.shares` submodule (proto = "virtiofs", D1):
  #
  #   { tag, source, mountPoint, proto = "virtiofs", readOnly }
  #
  # `tag` derives deterministically from the bind name (sanitised to
  # [A-Za-z0-9_.-]); tags become virtiofsd program names and socket-path
  # fragments, so they must stay filesystem/socket-safe and unique WITHIN a
  # guest — the assertMsg below fails loudly on a sanitisation collision
  # rather than letting two shares fight over one tag. Cross-category
  # uniqueness against the backend-injected shares (the guest wrapper's
  # `journal` and `ro-store` tags) is asserted by the consuming module,
  # which sees the whole share list; this function only judges its own
  # renders.
  #
  # NOTE: `source` keeps the container backend's hostPath verbatim — the
  # hosting backend must have created those directories (the microvm host
  # adapter seeds them through the contract's tmpfiles folds; upstream
  # microvm.nix's 10-microvm tmpfiles settings additionally pre-create
  # share source directories).
  virtiofs-shares-for =
    name:
    let
      # Character-level sanitiser (Nix has no regex substitution in stdlib):
      # keep [A-Za-z0-9_.-], map everything else to '-'.
      sanitise-tag =
        s:
        lib.concatStrings (
          map (c: if builtins.match "[A-Za-z0-9_.-]" c != null then c else "-") (lib.stringToCharacters s)
        );

      binds = bind-mounts-for name;
      bindNames = builtins.attrNames binds;
      tags = map sanitise-tag bindNames;

      collided = lib.filter (t: builtins.length (lib.filter (x: x == t) tags) > 1) (lib.unique tags);

      empty = builtins.filter (t: t == "") tags;
    in
    assert lib.assertMsg (collided == [ ])
      "guest-contract.virtiofs-shares-for: guest '${name}' has virtiofs share-tag collision(ies) ${builtins.toJSON (lib.unique collided)} after sanitisation; bind names must map to distinct [A-Za-z0-9_.-] tags — rename the inventory share entries.";
    assert lib.assertMsg (empty == [ ])
      "guest-contract.virtiofs-shares-for: guest '${name}' has an inventory share whose name sanitises to an EMPTY virtiofs tag; share names must contain at least one [A-Za-z0-9_.-] character.";
    map (
      bindName:
      let
        bind = binds.${bindName};
      in
      {
        tag = sanitise-tag bindName;
        source = bind.hostPath;
        inherit (bind) mountPoint;
        proto = "virtiofs";
        readOnly = bind.isReadOnly;
      }
    ) bindNames;

  # ---------------------------------------------------------------------------
  # Journald harvest (microvm backend)
  # ---------------------------------------------------------------------------

  # Host-side symlink making a microvm guest's harvested journal visible
  # under the host's /var/log/journal tree. Mirrors the recovered legacy
  # microvm-host rule (git show c8ca3184^:modules/microvm-host/default.nix)
  # verbatim in shape. The harvest DIRECTORY is hostname-keyed per decision
  # D4 (/var/lib/microvms/<hostname>/journal, the convention recorded in
  # modules/impermanence and emitted by lib/microvm's
  # generate-journald-share); the INNER per-machine subdirectory is keyed by
  # the guest's machine id, which the caller must pass as the guest's
  # RENDERED systemd.machineId (same rendered-value discipline as
  # agenix-tmpfiles-rules — see .tmp/phase1a-notes.md). The consuming host
  # adapter asserts rendered-vs-contracted machine-id agreement, so a future
  # override fails loudly instead of silently orphaning harvest dirs.
  journald-symlink-rule =
    name: machineId:
    "L+ /var/log/journal/${machineId} - - - - /var/lib/microvms/${name}/journal/${machineId}";

  # ---------------------------------------------------------------------------
  # Resource limits
  # ---------------------------------------------------------------------------

  # The inventory container limits ({ cpuQuota, memoryMax, ... }) mapped to
  # systemd unit properties, ready to merge onto container@<name>.service's
  # serviceConfig. Mirrors containers.nix `containerServiceLimits` for a
  # single guest.
  limit-properties-of =
    name:
    let
      limits = lib.intersectAttrs limit-properties (entry-of name).container or { };
    in
    lib.optionalAttrs (limits != { }) {
      serviceConfig = lib.mapAttrs' (opt: value: lib.nameValuePair limit-properties.${opt} value) limits;
    };

  # Aggregate the per-guest unit fragments into a systemd.services attrset,
  # mirroring containers.nix `containerServiceLimits`: guests without
  # inventory limits contribute nothing (the key is omitted, not emptied).
  service-limits-for =
    names:
    lib.foldl' (
      acc: name:
      let
        fragment = limit-properties-of name;
      in
      lib.recursiveUpdate acc (lib.optionalAttrs (fragment != { }) { "container@${name}" = fragment; })
    ) { } names;

  # ---------------------------------------------------------------------------
  # Network intent (MAC-address keyed, backend agnostic)
  # ---------------------------------------------------------------------------

  # Interface intent for a guest: the MAC the hosting backend must attach
  # to the guest and the VLAN/bridge it belongs to. Null defaults stated
  # honestly: macAddress and vlan fall back to null when the inventory
  # entry does not declare them (only the 20 VLAN-backed fleet entries do;
  # the remaining inventory entries have neither). Because the bridge name
  # is derived from the vlan, iface-intent is only meaningful for
  # VLAN-backed guests: a null-vlan caller is REJECTED by the assertMsg
  # below (naming the guest) instead of silently yielding a nonsense
  # "br-null" bridge, and a missing macAddress stays a legitimate null for
  # backends that do not need MAC attachment.
  iface-intent =
    name:
    let
      entry = entry-of name;
      vlan = entry.vlan or null;
    in
    assert lib.assertMsg (vlan != null)
      "guest-contract.iface-intent: guest '${name}' declares no 'vlan' in the shared inventory (common/config.nix); iface-intent is only defined for VLAN-backed guests — declare a vlan for this guest or give the caller a non-networking accessor.";
    {
      macAddress = entry.macAddress or null;
      inherit vlan;
      bridge = "br-${vlan}";
    };

  # ---------------------------------------------------------------------------
  # Fleet assembly helpers
  # ---------------------------------------------------------------------------

  # Select inventory entries for the given guest names (host-side callers
  # supply their backend-selected subset; ordering follows the given list).
  guests-named = names: lib.map entry-of names;

  # ---------------------------------------------------------------------------
  # Backend partitioning (Phase 3, Task 3.1)
  # ---------------------------------------------------------------------------

  # Legal values of the per-guest `backend` inventory flag
  # (common/config.nix `hosts` entries). Fleet membership is
  # DECLARATION-based: only entries carrying a `backend` attribute join a
  # fleet roster. That is what keeps a mixed-fleet host's rendered roster
  # exact while the schema rolls out tree-wide — the vast majority of the
  # inventory describes standalone hardware/services that must NEVER be
  # dragged into anyone's fleet. Semantically an absent flag still denotes
  # the DEFAULT "container" backend for any consumer interpreting it (the
  # plan's default), so pre-schema entries behave exactly as before; only
  # roster participation requires the declaration.
  valid-backends = [
    "container"
    "microvm"
  ];

  # Derived roster: names of the inventory entries declaring the given
  # backend, in attrNames (sorted) order. Eval-time validation collects
  # EVERY malformed declaration in the inventory (illegal backend value,
  # non-positive/non-integer memoryMb) into ONE assertMsg failure naming
  # each offender, instead of failing on the first — a typo like "Microvm"
  # must never silently orphan a guest (plan §8 silent-partition-mismatch risk
  # row). Pure inventory reads only; safe to call at module config time.
  backends-of =
    backend:
    let
      entryProblems =
        name:
        let
          entry = hosts.${name};
          declared = entry.backend or null;
          memoryMb = entry.memoryMb or null;
        in
        (lib.optionals (declared != null && !(builtins.elem declared valid-backends)) [
          "'${name}' declares backend ${builtins.toJSON declared}, which is not one of ${builtins.toJSON valid-backends}"
        ])
        ++ (lib.optionals (memoryMb != null && (!builtins.isInt memoryMb || memoryMb <= 0)) [
          "'${name}' declares memoryMb ${builtins.toJSON memoryMb}, which is not a positive integer"
        ]);

      problems = lib.flatten (builtins.map entryProblems (builtins.attrNames hosts));
    in
    assert lib.assertMsg (problems == [ ])
      "guest-contract.backends-of: invalid backend declarations in the shared inventory (common/config.nix): ${builtins.concatStringsSep "; " problems}. Fix the offending entries, or REMOVE a declaration to take that guest out of every fleet roster (absence = not a fleet guest).";
    builtins.filter (name: (hosts.${name}.backend or null) == backend) (builtins.attrNames hosts);

  # NOTE: there is deliberately no fleet-level tmpfiles aggregator here.
  # containers.nix composes systemd.tmpfiles.rules as three separate folds
  # over the guest set — varLib `d` directory rules (derived from
  # bind-mount host paths minus state-host-paths, /dev//run excluded),
  # then agenix rules (from each guest's RENDERED age.identityPaths), then
  # seed rules (state-files-for). Reproduce that composition in the host
  # adapter using the per-guest functions above; a single interleaved
  # aggregate would silently drop guest-declared agenix identities.
}
