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

  # Backend-neutral bind declarations for a guest: the agenix identity
  # directory, the state files, and the curated inventory shares — all as
  # { hostPath, mountPoint, isReadOnly } keyed by bind name. Mirrors the
  # bindMounts synthesis in containers.nix.
  #
  # Share handling is NARROWED to share-bind-keys above (plus each entry's
  # `name`, consumed as the bind key): an inventory share carrying any other
  # key trips the assertMsg below rather than being dropped or forwarded.
  # Guests whose inventory entry declares no `shares` at all contribute
  # only the agenix/state mounts (`entry.shares or [ ]` — least surprising
  # for a library helper: every current inventory entry declares shares,
  # empty lists included, so the default is presently unreachable; it only
  # future-proofs non-inventory callers instead of throwing on absent data).
  bind-mounts-for =
    name:
    let
      entry = entry-of name;
      shares = entry.shares or [ ];
    in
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
    ) { } shares;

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

  # NOTE: there is deliberately no fleet-level tmpfiles aggregator here.
  # containers.nix composes systemd.tmpfiles.rules as three separate folds
  # over the guest set — varLib `d` directory rules (derived from
  # bind-mount host paths minus state-host-paths, /dev//run excluded),
  # then agenix rules (from each guest's RENDERED age.identityPaths), then
  # seed rules (state-files-for). Reproduce that composition in the host
  # adapter using the per-guest functions above; a single interleaved
  # aggregate would silently drop guest-declared agenix identities.
}
