# Thin container-guest adapter.
#
# All guest behaviour shared across backends (stable machine id, networkd
# DHCP, root SSH, sleep/PM disabling, resolv.conf policy) lives in
# modules/guest-base. This wrapper only:
#
#   - pulls in the backend-specific option surface and support modules, and
#   - translates the container-specific state-bind flag into the
#     backend-neutral guest-base switch.
#
# Public option surface is unchanged: container-guest.stateBindMounts keeps
# its default (false) and semantics; hosts/dragonite/containers.nix continues
# to set it and the guest renders exactly as before.
{
  config,
  ...
}:
{
  imports = [
    ../../options/modules/container-guest
    ../guest-base
    ../ssh
    ../../options/modules/systemd
  ];

  # When the container host provides a state directory bind-mount, /etc
  # state arrives through the mount and environment.etc must stay out of
  # the way (activation cannot replace a bind-mounted path with a symlink).
  config.guest-base.boundStateDir = config.container-guest.stateBindMounts;
}
