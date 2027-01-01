# Build shim for MICROVM guests exposed as standalone nixosConfigurations
# (lib/host.nix extend-host-as-microvm; registration in linux/default.nix).
#
# A guest has no physical boot disk: on dragonite it is booted by the
# microvm-host adapter's qemu machinery, and its toplevel is only ever built
# as a NESTED evaluation inside microvm.vms.<name>. The standalone exposure
# exists for the standard host pattern (topology graph presence, CI eval,
# build-vm experimentation) — and for THAT the stock boot assertions must be
# stood down exactly as modules/build-container-shim does for the container
# backend: no GRUB (nothing to install a bootloader on) and a tmpfs root
# (no device to point fileSystems."/" at).
#
# The two shims are deliberately SEPARATE five-line modules rather than one
# shared definition: the backend name belongs in the module identity (each
# future guest roster reads its own seam), and duplicating these five lines
# is cheaper than an abstraction with two callers and a shared history.
_: {
  boot.loader.grub.enable = false;
  fileSystems."/" = {
    device = "none";
    fsType = "tmpfs";
  };
}
