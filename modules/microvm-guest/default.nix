# MicroVM guest adapter — the guest-side half of the qemu backend.
#
# Phase 2 of the guest backend abstraction plan (§3, Task 2.1): a THIN
# wrapper mirroring modules/container-guest. All backend-neutral guest
# behaviour (stable md5(hostname) machine id, MAC-matched networkd DHCP,
# root SSH from the shared inventory, sleep/PM off, host resolv.conf
# ignored) lives in modules/guest-base and is inherited unchanged; this
# module adds only the microvm.nix-specific facts:
#
#   - virtiofs shares that PARITY-FIRST mirror the container backend's
#     bind-mount semantics share-for-share (lib/guest-contract's
#     virtiofs-shares-for renders the same binds as bind-mounts-for:
#     agenix identity dir, per-file state seeds, curated inventory
#     shares). Decision D2 (baked-closure store strategy) is DEFERRED:
#     the recovered legacy whole-store share is kept for now, which means
#     TODO #7 (a compromised guest can browse the host's /nix/store) is
#     KNOWLEDGINGLY ACCEPTED until that decision lands — the share below
#     is the only place that leak enters the design.
#   - the journald harvest share/keying per decision D4: harvest dir
#     /var/lib/microvms/<hostname>/journal (hostname-keyed, the repo
#     standard shared with modules/impermanence and the host adapter's
#     symlink rule), guest side mounted at /var/log/journal.
#   - the agenix#45 neededForBoot safeguard recovered from the legacy
#     guest module (git show c8ca3184^:modules/microvm-guest/default.nix):
#     the /agenix share must be mounted before agenix attempts decryption,
#     so it is flagged neededForBoot when the guest actually has age
#     identities.
#   - a TAP interface carrying the guest's inventory MAC address, so
#     guest-base's backend-agnostic MAC-matched DHCP unit (01-wired-mac)
#     sees the same address the host-side bridge topology expects. The
#     host adapter joins the tap to br-<vlan> via networkd (single naming
#     source: lib/microvm's tap-id-of).
#   - D1 (adopted): hypervisor pinned to "qemu" via mkDefault — the only
#     hypervisor with unrestricted virtiofs shares + control socket at this
#     microvm.nix pin; VFIO passthrough path depends on it.
#
# Power management is off via guest-base (powerManagement.enable = false),
# as with every backend.
#
# PREMISE: this wrapper is evaluated as a GUEST inside a
# microvm.vms.<name> declaration (or an equivalent recursive-microvm host,
# detectable via lib/microvm's is-recursive-microvm predicate), where the
# upstream microvm.nix guest module is guaranteed present — microvm.nix's
# host module PREPENDS nixos-modules/microvm to every nested vms eval, so
# importing it again here would be redundant (and the legacy double-import
# guard via specialArgs.microvm is obsolete: no live module reads it any
# more). Standalone import onto a host without the microvm guest module
# fails loudly on undefined microvm.* options — intentional.
#
# The legacy option fragments in options/modules/microvm-guest (mac,
# macvtap) belong to the withdrawn macvtap-on-VLAN-netdev design and are
# deliberately NOT reused: taps on existing bridges retire the
# macvtap-creation race the old ordering hacks existed to paper over.
{
  config,
  lib,
  self,
  ...
}:
let
  inherit (self.lib) guest-contract;
  inherit (self.lib.microvm) generate-journald-share tap-id-of;

  hostName = config.networking.hostName;

  # Inventory entry for this guest, keyed by hostname (same degraded
  # fallback guest-base uses for guests absent from the inventory).
  entry = self.common.config.hosts.${hostName} or { };

  # The MAC this guest's tap must carry; also what guest-base's
  # 01-wired-mac DHCP unit matches on.
  macAddress = entry.macAddress or null;

  # Recovered from the legacy guest module: agenix identities only matter
  # when the rendered config actually declares any.
  agenixRequired = (config.age.identityPaths or [ ]) != [ ];

  # Parity-first shares: the contract's bind-mount surface re-rendered as
  # virtiofs descriptors (agenix identity dir, state-file seeds, curated
  # inventory shares). See virtiofs-shares-for's docstring for the tag
  # sanitisation and intra-render collision rules.
  parityShares = guest-contract.virtiofs-shares-for hostName;

  # D4 journald harvest, straight from lib/microvm (matches the faq
  # convention the legacy module documented): host
  # /var/lib/microvms/<hostname>/journal <-> guest /var/log/journal,
  # tag "journal", dedicated socket.
  journalShare = generate-journald-share hostName;

  # DEFERRED DECISION D2 / KNOWN LEAK (TODO #7): the recovered legacy
  # whole-store share. Keeps parity with the container world (guests
  # resolve the full host store, as nspawn closures effectively do) at the
  # cost of a compromised guest being able to read the host store. Retire
  # by choosing a baked-closure root image (erofs/squashfs store disk)
  # when D2 is settled. mountPoint /nix/.ro-store is bind-mounted onto
  # /nix/store read-only by microvm.nix's mounts.nix; neededForBoot for
  # it comes from upstream, not here.
  roStoreShare = {
    source = "/nix/store";
    mountPoint = "/nix/.ro-store";
    tag = "ro-store";
    proto = "virtiofs";
  };

  shares = parityShares ++ [
    journalShare
    roStoreShare
  ];

  shareTags = map ({ tag, ... }: tag) shares;
in
{
  imports = [
    # Backend-neutral behaviour (machine-id, DHCP-by-MAC, SSH, PM off).
    ../guest-base
    # Fleet SSH surface (known_hosts + shared age identities) exactly as
    # the container-guest wrapper pulls it in — parity between backends.
    ../ssh
    # The repo's systemd.machineId option fragment, mirroring
    # container-guest's import set (guest-base references the option).
    ../../options/modules/systemd
  ];

  config = {
    # Backend state-model translation (the microvm analogue of
    # container-guest.stateBindMounts = true): the guest's persistent /etc
    # state (machine-id, ssh host keys) arrives through the host's virtiofs
    # shares rendered from the contract, so environment.etc must stay out
    # of the way — activation cannot replace a mount-provided path.
    #
    # mkForce because guest host directories STILL import container-guest
    # (pre-abstraction residue), and that wrapper defines the same neutral
    # switch unconditionally from container-guest.stateBindMounts — two
    # unconditional definitions would conflict at merge. The backend fact
    # belongs to THIS adapter (qemu ⇒ share-provided state), so it wins
    # deterministically. Phase 3 cleanup: guest directories should stop
    # importing container-guest under the microvm backend (or gate it), at
    # which point the force can be relaxed to a plain assignment.
    guest-base.boundStateDir = lib.mkForce true;

    # Fail loudly rather than boot a network-less VM: the parity networking
    # design attaches a TAP carrying the inventory MAC so guest-base's
    # MAC-matched DHCP unit works unchanged across backends. A guest with
    # no macAddress in the inventory needs a deliberate wiring decision
    # (Phase 3 concern), not a silently absent NIC.
    assertions = [
      {
        assertion = macAddress != null;
        message = "microvm-guest: guest '${hostName}' declares no 'macAddress' in the shared inventory (common/config.nix); the qemu backend attaches a TAP carrying that MAC (matched by guest-base's 01-wired-mac DHCP unit). Declare a macAddress, or wire this guest's networking some other way deliberately.";
      }
      {
        assertion = builtins.length shareTags == builtins.length (lib.unique shareTags);
        message = "microvm-guest: guest '${hostName}' renders duplicate virtiofs share tags among ${builtins.toJSON shareTags}; tags name virtiofsd programs and socket paths within the guest and must be unique (reserved: the backend-injected 'journal' and 'ro-store'). Rename the colliding inventory share entries.";
      }
    ];

    # Single nested microvm attrset (statix repeated_keys: the dotted
    # assignments below would otherwise repeat the `microvm` key three
    # times — value-neutral collapse, same resolution as the Phase 1b
    # systemd.network fix).
    microvm = {
      # D1 (adopted): qemu is the only unrestricted hypervisor at this pin
      # (virtiofs shares + control socket + the VFIO passthrough path).
      # mkDefault keeps an exceptional guest able to override deliberately.
      hypervisor = lib.mkDefault "qemu";

      # Feed the repo-standard machine id (guest-base pins
      # systemd.machineId = md5(hostname)) into microvm.nix's plumbing so
      # the SMBIOS uuid, machined registration and hostId all agree with
      # it, and upstream's image-level /etc/machine-id rendering emits
      # exactly the content the host's contract seed rules carry. Without
      # this, the upstream default (sha256-derived UUID of the hostname)
      # would desync the guest's machine id from the host-side
      # /agenix/<machine-id>/ and journald-harvest keying (asserted sync
      # on the host adapter).
      machineId = config.systemd.machineId;

      # The guest's NIC: a host-side TAP (created by
      # microvm-tap-interfaces@ before microvm@ starts) carrying the
      # inventory MAC; the host adapter joins it to br-<vlan> with a
      # networkd match unit (upstream idiom: examples/microvms-host.nix
      # matches tap names onto a bridge). No forwardPorts: bridged L2
      # networking gives the guest a real address via DHCP, mirroring the
      # container backend's veth-on-bridge world. Emitted only when the
      # inventory declares a MAC (upstream's interface submodule requires
      # a concrete mac); the assertion above is the loud failure path for
      # guests without one.
      interfaces = lib.optionals (macAddress != null) [
        {
          type = "tap";
          id = tap-id-of hostName;
          # Upstream's interface submodule option is `mac` (the repo's
          # inventory calls the same fact macAddress).
          mac = macAddress;
        }
      ];

      # Parity-first virtiofs shares (see the let-bindings above): the
      # contract-rendered container-bind mirrors, the D4 journald
      # harvest, and the deferred-D2 read-only store share.
      inherit shares;
    };

    # Recovered agenix#45 lesson (legacy guest module): the filesystem
    # carrying the age identities must be mounted before agenix tries to
    # decrypt secrets — otherwise decryption fails far earlier than the
    # normal mount timing (https://github.com/ryantm/agenix/issues/45).
    # The legacy module flagged the whole /var/lib share neededForBoot;
    # under the parity design there is no whole-/var/lib share — the only
    # boot-critical mount is the agenix identity directory, so that is
    # what gets the flag (conditional on the guest actually having age
    # identities, exactly as the legacy module did).
    fileSystems = lib.optionalAttrs agenixRequired {
      "/agenix" = {
        neededForBoot = true;
      };
    };
  };
}
