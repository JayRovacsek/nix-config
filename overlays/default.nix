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

  # Handbrake's private ffmpeg-hb derivation layers the A-series patches from
  # its vendored contrib/ffmpeg tree — written against the ffmpeg 8.0.2/8.1.2
  # vintage HandBrake tracks — onto nixpkgs' ffmpeg_8-full, which has since
  # moved to 8.1.4. The A26 movenc fix (fix
  # mov_create_dvd_sub_decoder_specific_info) has landed upstream in ffmpeg
  # itself, so patch detects it as already applied, exits non-zero, and the
  # derivation fails. This only surfaces when ffmpeg-hb must be built from
  # source: the cuda-flavoured guest package sets have no binary-cache
  # coverage. The expression let-binds ffmpeg-hb privately (only passthru
  # exposes it), so remap handbrake's buildInputs and filter the now-redundant
  # patch from whichever input carries it — a semantic no-op, since the fix is
  # already in the base tree. Drop this override once a nixpkgs pin bumps past
  # the conflict.
  handbrake = _: prev: {
    handbrake = prev.handbrake.overrideAttrs (old: {
      buildInputs = builtins.map (
        d:
        if builtins.any (p: builtins.match ".*/A26-.*" (toString p) != null) (d.patches or [ ]) then
          d.overrideAttrs (o: {
            patches = builtins.filter (p: builtins.match ".*/A26-.*" (toString p) == null) (o.patches or [ ]);
          })
        else
          d
      ) (old.buildInputs or [ ]);
    });
  };

  # Immich's ML stack evaluates onnxruntime with cudaSupport forced on, which
  # hands CUDA 13.5's full support list to CMAKE_CUDA_ARCHITECTURES. The
  # vendored FP4 MoE kernels instantiate cvt.e2m1x2.f32 for plain sm_107
  # under an architecture guard, but that instruction family needs an
  # accelerated (a-suffix) target, so ptxas hard-aborts the translation unit
  # ("Ptx assembly aborted due to errors") and sinks nidoking's
  # immich-machine-learning closure — and thereby dragonite's toplevel —
  # since no binary cache covers the cuda flavour. Drop the lone
  # unacceleratable entry from the rendered flag: every mainstream target
  # survives, and FP4 MoE — unused by immich's CLIP/OCR models — stays
  # compilable on the accelerated targets. Revisit when an upstream pin
  # fixes the guard or narrows the list.
  onnxruntime = _: prev: {
    onnxruntime = prev.onnxruntime.overrideAttrs (old: {
      cmakeFlags = builtins.map (
        f:
        if builtins.isString f then
          let
            s = f;
            m = builtins.match "(.*)-DCMAKE_CUDA_ARCHITECTURES[^=]*=([0-9a-zA-Z;-]+)" s;
          in
          if m != null && builtins.any (a: a == "107") (builtins.split ";" (builtins.elemAt m 1)) then
            "-DCMAKE_CUDA_ARCHITECTURES="
            + builtins.concatStringsSep ";" (
              builtins.filter (a: builtins.isString a && a != "107") (builtins.split ";" (builtins.elemAt m 1))
            )
          else
            f
        else
          f
      ) (old.cmakeFlags or [ ]);
    });
  };
}
