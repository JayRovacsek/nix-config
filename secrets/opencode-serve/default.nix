let
  keys = import ../../common/keys.nix { };
in
{
  # Password for the jailed OpenCode serve daemon (services.opencode-serve-jail)
  # on missingno. Recipients: the hardware-token identities missingno
  # demonstrably decrypts with (see the common/keys.nix comments), plus Jay's
  # personal keys for offline recovery, mirroring secrets/git/default.nix.
  # The root secrets/default.nix namespaces this folder automatically.
  # Plaintext shape is a single dotenv line `OPENCODE_PASSWORD=…` (never a bare
  # value), consumed verbatim via env-file by services.opencode-serve-jail;
  # regenerating invalidates previously-paired sessions/devices. Re-create by
  # encrypting anew against these four recipients — never hand-edit ciphertext.
  "password.age".publicKeys = with keys; [
    hardware-token-primary-key
    hardware-token-secondary-key
    jay-primary-key
    jay-secondary-key
  ];
}
