_: {
  # The pinned nixpkgs pythonMetadataCheckHook resolves the installed
  # distribution by pname, but the deluge-gtk 2.2.0 sdist ships no matching
  # dist-info metadata, failing the phase with "No package metadata was found
  # for deluge-gtk" (same class as pkgs/by-name/gr/graphify, which disables
  # the hook the same way). Drop the metadata check until upstream packaging
  # improves. `deluge` is historically an alias of `deluge-gtk`, so both
  # names are overridden to keep consumers on the fixed derivation.
  deluge-gtk =
    _: prev:
    let
      delugeGtkFixed = prev.deluge-gtk.overridePythonAttrs (_: {
        dontCheckPythonMetadata = true;
      });
    in
    {
      deluge = delugeGtkFixed;
      deluge-gtk = delugeGtkFixed;
    };

  dockutil-bin = _: prev: {
    dockutil-bin = prev.dockutil.override { fromSource = false; };
  };

  keepassxc = _: prev: {
    keepassxc =
      if prev.stdenv.hostPlatform.isDarwin then
        prev.stdenvNoCC.mkDerivation (finalAttrs: {
          pname = "keepassxc";
          version = "2.7.10";

          src = prev.fetchurl {
            url = "https://github.com/keepassxreboot/${finalAttrs.pname}/releases/download/${finalAttrs.version}/KeePassXC-${finalAttrs.version}-arm64.dmg";
            hash = "sha256-Sm6Aw2X02CinM58IYMNtlu4+P4tiOGksWh++684l+54=";
          };

          sourceRoot = ".";

          nativeBuildInputs = [ prev.undmg ];

          installPhase = ''
            runHook preInstall
            mkdir -p $out/Applications
            cp -r *.app $out/Applications
            runHook postInstall
          '';

          meta = with prev.lib; {
            sourceProvenance = with prev.lib.sourceTypes; [ binaryNativeCode ];
            platforms = platforms.darwin;
          };
        })
      else
        prev.keepassxc;
  };

  aggregateModules = _: prev: {
    aggregateModules =
      modules:
      let
        result = prev.aggregateModules modules;
        kernel = builtins.head modules;
      in
      if modules != [ ] && kernel ? target then result // { inherit (kernel) target; } else result;
  };

  opencv =
    _: prev:
    let
      opencvStubbed = prev.opencv4.overrideAttrs (old: {
        cmakeFlags = (old.cmakeFlags or [ ]) ++ [
          "-DCUDA_CUDA_LIBRARY=${prev.cudaPackages.cuda_cudart}/lib/stubs/libcuda.so"
        ];
      });
    in
    {
      opencv = opencvStubbed;
      opencv4 = opencvStubbed;
    };
}
