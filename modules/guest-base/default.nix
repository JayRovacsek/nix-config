# Shared guest base behaviour, backend-neutral.
#
# Everything every guest in the party fleet needs regardless of whether it
# runs as a systemd-nspawn container or a microvm:
#
#   - a stable machine id (md5 of the hostname), with the journald log
#     harvest on the host depending on it staying constant,
#   - networkd DHCP, matched on the guest's inventory MAC address (the
#     backend-agnostic form of the old eth0-name match),
#   - root SSH using the shared inventory's public keys, plus an ed25519
#     host key when the inventory declares a publicHostKey for the guest,
#   - sleep/power-management disabled,
#   - host resolv.conf ignored in favour of DHCP-supplied resolver info.
#
# Facts come from the single NixOS module-system source of truth: the shared
# inventory (common/config.nix) via `self`. No per-host logic belongs here;
# backend adapters (modules/container-guest, modules/microvm-guest) wire
# backend-specific options into the neutral switches declared below.
{
  config,
  lib,
  self,
  ...
}:
let
  # Inventory entry for this guest, keyed by hostname. Falls back to an
  # empty set for guests absent from the inventory (MAC/pubkey-dependent
  # behaviour then degrades to the historical defaults).
  entry = self.common.config.hosts.${config.networking.hostName} or { };

  # The MAC the hosting backend attaches this guest to, when the inventory
  # declares one. networkd matches on this instead of a hardcoded
  # interface name so the same unit renders correctly under every backend
  # (containers present the veth as eth0; microvms keep their virtio
  # naming).
  macAddress = entry.macAddress or null;

  # Root SSH uses the fleet-wide operator keys from the shared inventory.
  authorizedKeys = self.common.config.services.openssh.public-keys;
in
{
  options.guest-base.boundStateDir = lib.mkOption {
    type = lib.types.bool;
    default = false;
    description = ''
      Whether the guest's persistent /etc state (machine-id, ssh host keys)
      is provided by the hosting backend's mounts (bind-mounts or virtiofs
      shares) instead of being built from environment.etc. Set by backend
      adapters that synthesise state directories on the host, e.g.
      container-guest.stateBindMounts.
    '';
  };

  config = {
    # Ensure a machine id exists and is stable on the host - this is required
    # to ensure consistent mount of the journald logs back to the host.
    #
    # When the guest's state is mount-provided (guest-base.boundStateDir),
    # /etc/machine-id arrives via that mount and environment.etc must stay
    # out of the way: activation cannot replace a bind-mounted path with a
    # symlink.
    environment.etc."machine-id" = lib.mkIf (!config.guest-base.boundStateDir) {
      mode = "0644";
      text = ''
        ${config.systemd.machineId}
      '';
    };

    # Blunt approach to ensuring stable machine id.
    # TODO: review if there might be a better method to generating this
    # however this is likely not problematic while duplicate host names
    # are unlikely to exist within an environment.
    systemd.machineId = builtins.hashString "md5" config.networking.hostName;

    # Ensure we're using networkd & open ssh.
    networking = {
      firewall.allowedTCPPorts = [ 22 ];
      useNetworkd = true;
      # Disable this - we want to leverage the DHCP responses
      # https://github.com/NixOS/nixpkgs/blob/84aceb4288d260c86c624ca926cd402557a6cf67/nixos/modules/virtualisation/container-config.nix#L26
      useHostResolvConf = false;
    };

    # Disable power management options.
    powerManagement.enable = false;

    systemd = {
      # Suppress the unit that would otherwise rewrite the (deliberately
      # stable, inventory-derived) machine id on first boot.
      suppressedSystemUnits = [ "systemd-machine-id-commit.service" ];

      # Basic config asking for DHCP via the wired interface.
      #
      # Interface matching is decided here once, backend-neutrally:
      #   - "00-wired" keeps the historical eth0-name match, preserving the
      #     byte-identical rendered unit for the container path (inside a
      #     container netns the veth is always eth0);
      #   - "01-wired-mac" adds the MAC-address match from the shared
      #     inventory, which is what makes the same module correct for
      #     backends that do not guarantee the eth0 name. Both units carry
      #     an identical payload, so merging them is a no-op.
      #
      # Sanctioned delta of the guest-contract refactor (plan Task 1.2):
      # the eth0 match is retained for byte-equivalence; the MAC match is
      # the go-forward mechanism.
      network.networks = {
        "00-wired" = {
          enable = true;
          # This is always the default within container settings:
          # https://github.com/NixOS/nixpkgs/blob/d233902339c02a9c334e7e593de68855ad26c4cb/nixos/modules/virtualisation/nixos-containers.nix#L60
          matchConfig.Name = "eth0";
          networkConfig.DHCP = "yes";
        };
      }
      // lib.optionalAttrs (macAddress != null) {
        "01-wired-mac" = {
          enable = true;
          matchConfig.MACAddress = macAddress;
          networkConfig.DHCP = "yes";
        };
      };

      sleep.settings.Sleep = {
        AllowHibernation = "no";
        AllowSuspend = "no";
      };
    };

    services.openssh = {
      enable = true;
      # When the shared inventory (common/config.nix) declares a public key
      # for this host, the keypair arrives via the backend's state mounts
      # (e.g. container-guest.stateBindMounts); point sshd at it instead of
      # letting sshd-keygen mint a new one on every start.
      hostKeys = lib.mkIf ((entry.publicHostKey or null) != null) [
        {
          type = "ed25519";
          path = "/etc/ssh/ssh_host_ed25519_key";
        }
      ];
      settings = {
        PermitRootLogin = "yes";
        PasswordAuthentication = false;
      };
    };

    users.users.root.openssh.authorizedKeys.keys = authorizedKeys;
  };
}
