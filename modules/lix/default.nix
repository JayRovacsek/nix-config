{
  pkgs,
  self,
  ...
}:
let
  # Three upstream test assets in LiX 2.96.0 (rev
  # f67b34faf17756bac7b30d7946f70d9bea92ae2d) break the derivation's
  # installcheck phase against current dependencies:
  #   * tests/functional2/conftest.py: the deprecated --tap-stream flag
  #     implicitly recomputes dest `tap_stream`, colliding with the dest
  #     pytest core already assigns to --tap (ValueError at collection).
  #   * tests/functional/mtls-substituter-ssl-client-cert.sh and
  #     tests/functional2/store/test_fetch_credentials.py both issue
  #     localhost certificates carrying only a CN; strict TLS verifiers
  #     reject CN-only certificates outright, so both issuers gain a SAN
  #     via an extension file (-extfile is portable across OpenSSL
  #     releases; `x509 -addext` is not).
  # Upstream test-harness debt rather than product defects: patch in place
  # so the check suite stays enforced instead of being silenced with
  # doCheck = false. Mirrored in apps/update-packages.nix.
  lix = self.inputs.lix.packages.${pkgs.stdenv.hostPlatform.system}.default.overrideAttrs (
    _final: prev: {
      patches = (prev.patches or [ ]) ++ [
        ../../overlays/patches/lix/0001-functional2-tap-shared-dest.patch
        ../../overlays/patches/lix/0002-functional-mtls-server-cert-san.patch
        ../../overlays/patches/lix/0003-functional2-fetch-credentials-server-san.patch
      ];
    }
  );
in
{
  # nix-monitored exposes the same class-agnostic module under both
  # `nixosModules` and `darwinModules`, so one import covers Linux and Darwin.
  imports = [ self.inputs.nix-monitored.nixosModules.default ];

  # Build the package for the host system and drive it with Lix.
  # `notify` is set explicitly because nix-monitored's own default uses the
  # deprecated `stdenv.isLinux`; providing a value here keeps the same
  # Linux-only behaviour without forcing that deprecated default.
  nix.monitored = {
    enable = true;
    notify = pkgs.stdenv.hostPlatform.isLinux;
    package = self.inputs.nix-monitored.packages.${pkgs.stdenv.hostPlatform.system}.default.override {
      nix = lix;
    };
  };
}
