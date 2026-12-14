let
  keys = import ../../common/keys.nix { };
in
{
  # Password for the jailed OpenCode serve daemon (services.opencode-serve-jail)
  # on missingno. Recipients: the hardware-token identities missingno
  # demonstrably decrypts with (see the common/keys.nix comments), plus Jay's
  # personal keys for offline recovery, mirroring secrets/git/default.nix.
  # The root secrets/default.nix namespaces this folder automatically.
  "password.age".publicKeys = with keys; [
    hardware-token-primary-key
    hardware-token-secondary-key
    jay-primary-key
    jay-secondary-key
  ];
}
