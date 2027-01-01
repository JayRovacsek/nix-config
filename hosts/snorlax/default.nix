# Guest configuration for snorlax — the fleet's FIRST microvm-backend guest
# (every FLEET entry above it in the inventory declares backend = "container";
# non-fleet inventory entries declare no backend at all).
# Runs the bundled Wazuh server (manager + API + indexer + dashboard) via
# modules/wazuh-server over the pinned wazuh-nixos flake input; identity
# (address/VLAN/MAC/memoryMb/shares) is declared in common/config.nix
# hosts.snorlax and consumed by the microvm-host adapter and guest contract.
#
# Deliberately NOT imported here (the adapter already provides them — see the
# vms fold in modules/microvm-host): modules/microvm-guest (prepended into
# this eval by the adapter, with modules/guest-base and modules/ssh behind
# it) and modules/container-guest (backend mismatch).
{ self, ... }:
{
  imports = with self.nixosModules; [
    agenix
    time
    timesyncd
    wazuh-server
  ];

  networking = {
    hostName = "snorlax";

    # Mirror guest-base's backend-agnostic stance (modules/guest-base sets
    # the same): systemd-networkd is the ONE manager. Without it the
    # standalone registration path (which does not import the adapter-
    # injected guest modules) would leave NixOS's default useDHCP = true
    # fighting the networkd units below for the same interfaces.
    useNetworkd = true;
  };

  # Belt-and-braces for a qemu guest: guest-base's MAC-matched DHCP unit is
  # backend-agnostic and presumes systemd-networkd. Containers inherited a
  # networkd-enabled base image; a fresh microvm.nix guest instantiation must
  # ask for it explicitly.
  systemd.network.enable = true;

  system.stateVersion = "26.05";
}
