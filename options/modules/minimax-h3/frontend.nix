# Standalone Web UI derivation for the resident MiniMax-H3 sd-server,
# option-A packaging of the upstream Web UI.
#
# Sourcing discipline (deliberate): the UI source is taken from the VERY SAME
# package attribute the engine builds from — pkgs.stable-diffusion-cpp-vulkan.src
# (examples/server/frontend, the leejet/sdcpp-webui git submodule materialised
# by that fetch). Exactly one pinned source, zero rev drift, no second
# fetchUrl. Provenance at the pinned rev:
#   * upstream engine rev  da1c031c0b1b0d3c4ee1a8fdfaa124be8eb8c723
#   * UI repo              https://github.com/leejet/sdcpp-webui (submodule)
#   * build contract       package.json "build" = `vite build` with
#                          vite-plugin-singlefile → a FULLY self-contained
#                          dist/index.html (all JS/CSS inlined), which is
#                          exactly what sd-server's --serve-html-path consumes
#                          (examples/server/routes_index.cpp reads that file
#                          and serves it as text/html at "/").
#   * server-side flags    verified against examples/server/runtime.cpp at the
#                          same rev: --serve-html-path <file>, --dgl-dir <dir>
#                          (default "dgl"), --output-dir <dir> (default
#                          <cwd>/output). --no-media-view deliberately NOT
#                          used: outputs stay browsable.
#
# Dependency policy: pnpm-lock.yaml drives a FIXED-OUTPUT dependency fetch
# (fetchPnpmDeps) consumed offline via pnpmConfigHook — the canonical nixpkgs
# pattern (cf. pkgs/by-name/eq/equicord). The submodule pins pnpm 10.15.1 via
# its packageManager field; we pair pnpm_10 with fetcherVersion 5 (virtual
# stores kept out of the archived deps).
{
  pkgs,
  # Engine package whose .src carries the submodule content. Overridable for
  # tests; production callers pass nothing (single-source discipline).
  sdcppPkg ? pkgs.stable-diffusion-cpp-vulkan,
  ...
}:
let
  frontendRoot = "${sdcppPkg.src}/examples/server/frontend";
in
pkgs.stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "minimax-h3-sd-server-webui";
  # Version tracks the engine tag the submodule was snapshotted at.
  version = "0.1.0+sdcpp.master-1203-da1c031";

  src = frontendRoot;

  pnpmDeps = pkgs.fetchPnpmDeps {
    inherit (finalAttrs) pname version src;
    pnpm = pkgs.pnpm_10;
    fetcherVersion = 5;
    # Populated from the fixed-output derivation's authoritative report on
    # first realisation (never guessed); mirrors the model-artefact
    # discipline: deny-by-default sentinel, single authoritative source.
    hash = "sha256-TvM5BQKjmEcqd4ixxD+F6jSfhPGZt1h7qep3Zt9L3DI=";
  };

  nativeBuildInputs = [
    pkgs.nodejs_22
    pkgs.pnpmConfigHook
    pkgs.pnpm_10
  ];

  buildPhase = ''
    runHook preBuild
    pnpm run build
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    mkdir -p "$out"
    cp -r dist/. "$out/"
    # Hard gate: the servable entry point MUST exist, or the wrapper's
    # --serve-html-path would point at a phantom.
    test -f "$out/index.html"
    runHook postInstall
  '';

  passthru = {
    inherit frontendRoot;
    uiRepo = "https://github.com/leejet/sdcpp-webui";
    # The file sd-server must be pointed at (routes_index.cpp contract).
    entryPoint = "$out/index.html";
  };

  meta = {
    description = "Self-contained sdcpp Web UI (vite single-file build) for MiniMax-H3 sd-server";
    # Arch-independent static assets; built wherever the engine builds.
    platforms = pkgs.stdenv.hostPlatform.platforms or [ "x86_64-linux" ];
  };
})
