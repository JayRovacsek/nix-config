{
  lib,
  stdenv,
  coreutils,
  fetchurl,
  pkgs,
  ...
}:
let
  # Pin the fat jar to an immutable release tag rather than a moving branch:
  # reproducibility rests on the checksum, and the Nix sandbox isolates the
  # build phase from the network, so vendoring the full Maven dependency
  # closure would be required to genuinely compile from source.
  #
  # Notes for future version bumps:
  # - GitHub releases remain mutable unless flagged immutable; the strict hash
  #   turns any silent asset swap into a loud build failure. Refresh hashes
  #   against trusted upstream metadata (the GitHub API reports a sha256
  #   digest per asset).
  # - The asset filename stays BedrockConnect-1.0-SNAPSHOT.jar at every tag;
  #   bumping touches three coordinates: the tag segment of `url`, `version`,
  #   and `hash`.
  # - `nix-update` cannot help here (src = null); see packages/default.nix.
  # Currently pinned: tag 1.73.0 -> commit a418fb9c3c752d3255f6c6d4c21bb91e9e5c19dc.
  bedrock-connect-bin = fetchurl {
    url = "https://github.com/Pugmatt/BedrockConnect/releases/download/1.73.0/BedrockConnect-1.0-SNAPSHOT.jar";
    hash = "sha256-h9qpTsKbqYdSCIscOvtAAVZ3zvf/xxvz2yQvwzOjaGY=";
  };

  # BedrockConnect >= 1.72.0 defaults to NetherNet mode, which requires
  # Java >= 17; Temurin JRE 21 is the current LTS runtime offered by
  # nixpkgs and replaces the former Java 8 baseline.
  #
  # The fat jar extracts its own libdatachannel natives at runtime and
  # dlopen()s them against system OpenSSL 3 (libcrypto.so.3). NixOS has
  # no global /usr/lib, so the linker needs openssl's lib dir spelled
  # out — upstream's eclipse-temurin images get libssl3 from Ubuntu for
  # free, and fail identically without it.
  wrapper = pkgs.writeShellScriptBin "bedrock-connect" ''
    export LD_LIBRARY_PATH="${
      lib.makeLibraryPath [ pkgs.openssl ]
    }''${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
    exec ${pkgs.temurin-jre-bin-21}/bin/java -jar ${bedrock-connect-bin} "$@"
  '';
in
stdenv.mkDerivation {
  pname = "bedrock-connect";
  version = "1.73.0";

  src = null;

  phases = [ "installPhase" ];

  installPhase = ''
    ${coreutils}/bin/mkdir -p $out/bin
    ${coreutils}/bin/cp -r ${wrapper}/bin/bedrock-connect $out/bin
  '';

  meta = {
    description = "Join any Minecraft Bedrock Edition server IP on Xbox One, Nintendo Switch, and PS4/PS5";
    homepage = "https://github.com/Pugmatt/BedrockConnect";
    license = lib.licenses.gpl3Only;
    mainProgram = "bedrock-connect";
    # Deliberately Linux-only: the sole consumer is the Linux server module.
    # Off-Linux the package is also dropped from the flake (see
    # packages/default.nix `otherSkipNonLinux`).
    platforms = lib.platforms.linux;
  };
}
