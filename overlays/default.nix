{ self, ... }:
{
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

  element-desktop = _: prev: {
    element-desktop = prev.element-desktop.overrideAttrs (
      old:
      let
        executableName = "element-desktop";
      in
      {
        desktopItem = prev.makeDesktopItem {
          name = "element-desktop";
          exec = "${executableName} --disable-gpu %u";
          icon = "element";
          desktopName = "Element";
          genericName = "Matrix Client";
          comment = old.meta.description;
          categories = [
            "Network"
            "InstantMessaging"
            "Chat"
          ];
          startupWMClass = "Element";
          mimeTypes = [ "x-scheme-handler/element" ];
        };
      }
    );
  };

  hello = _: prev: {
    hello = prev.hello.overrideAttrs (_old: rec {
      pname = "hello";
      version = "9001";

      src = prev.fetchurl {
        url = "mirror://gnu/hello/hello-${version}.tar.gz";
        sha256 = prev.lib.fakeHash;
      };

      doCheck = false;
    });
  };

  hello-unfree = _: prev: {
    hello-unfree = prev.hello-unfree.overrideAttrs (_old: {
      pname = "hello-unfree";
      version = "9002";
    });
  };

  jellyfin-wayland = _: prev: {
    jellyfin-media-player-wayland = prev.jellyfin-media-player.overrideAttrs (_: {
      autoPatchelfIgnoreMissingDeps = [ "libcuda.so.1" ];

      postPatch = ''
        substituteInPlace resources/meta/com.github.iwalton3.jellyfin-media-player.desktop \
          --replace 'Exec=jellyfinmediaplayer' 'Exec=env QT_QPA_PLATFORM=xcb jellyfinmediaplayer'
      '';
    });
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

  # TODO; fold any overlay definitions here into the exposed options
  # space within nix-options to nixd will happily identify those auto-completions
  lib =
    _: prev:
    let
      lib-net =
        (import "${self.inputs.lib-net}/net.nix" {
          inherit (self.inputs.nixpkgs_unstable) lib;
        }).lib.net;

      net = builtins.removeAttrs (lib-net [ "types" ]);

    in
    {
      lib = prev.lib.recursiveUpdate prev.lib {
        inherit net;
        types.net = lib-net.types;
      };
    };

  # nixpkgs' vmTools was refactored to expect `kernel` to be a real kernel
  # derivation exposing `target` (the kernel image filename). disko's
  # make-disk-image still passes `aggregateModules` (a buildEnv) as `kernel`,
  # which strips `target`, breaking `system.build.diskoImages`. Preserve the
  # kernel's `target` on the aggregated tree so `-kernel $out/<target>` works.
  aggregateModules = _: prev: {
    aggregateModules =
      modules:
      let
        result = prev.aggregateModules modules;
        kernel = builtins.head modules;
      in
      if modules != [ ] && kernel ? target then result // { inherit (kernel) target; } else result;
  };

  # Useful for SBCs when they will be missing modules that upstream definitions
  # expect but we won't use; e.g SATA
  makeModulesClosure = _: prev: {
    makeModulesClosure = x: prev.makeModulesClosure (x // { allowMissing = true; });
  };

  moonlight-wayland = _: prev: {
    moonlight-qt-wayland =

      let
        waylandFlags = "QT_QPA_PLATFORM=wayland";
      in
      prev.moonlight-qt.overrideAttrs (old: rec {
        runScript = "${waylandFlags} ${prev.moonlight-qt}/bin/${old.pname}";

        desktopItem = prev.makeDesktopItem {
          name = old.pname;
          desktopName = old.pname;
          comment = "Play your PC games on almost any device";
          genericName = "Game Streaming";
          exec = "${waylandFlags} ${prev.moonlight-qt}/bin/${old.pname}";
          # icon = "code";
          startupNotify = true;
          startupWMClass = old.pname;
          categories = [
            "Utility"
            "Game"
          ];
          keywords = [ "moonlight" ];
        };
      });
  };

  # See also: https://github.com/BKSalman/nix_config/commit/8d94944af411bfff74edafce18ea1d0ca4789bb9
  mpvpaper = _: prev: {
    mpvpaper = prev.mpvpaper.overrideAttrs (old: {
      patches = (old.patches or [ ]) ++ [ ./patches/mpvpaper.patch ];
    });
  };

  # See also: https://github.com/BKSalman/nix_config/commit/8d94944af411bfff74edafce18ea1d0ca4789bb9
  ranger = _: prev: {
    ranger = prev.ranger.overrideAttrs (old: {
      # This isn't 1.9.4 - we simply want to indicate we're utilising
      # a latter version than 1.9.3 and not break logic in home-manager-modules
      version = "1.9.4";
      src = prev.fetchFromGitHub {
        owner = "ranger";
        repo = "ranger";
        # https://github.com/ranger/ranger/commit/fe7c3b28067a00b0715399d811437545edb83e71
        rev = "fe7c3b28067a00b0715399d811437545edb83e71";
        sha256 = "sha256-KPCts1MimDQYljoPR4obkbfFT8gH66c542CMG9UW7O0=";
      };
      propagatedBuildInputs = old.propagatedBuildInputs ++ (with prev.python-prev; [ pylint ]);
    });
  };

  waybar = _: prev: {
    inherit (self.inputs.nixpkgs_unstable.legacyPackages.${prev.system}) waybar;
  };

  # The pinned nixpkgs flips opencv's WITH_CUDA on whenever config.cudaSupport
  # (the cuda package sets enable it fleet-wide), which makes the contrib
  # cudacodec module probe for CUDA_CUDA_LIBRARY — the proprietary driver
  # library Nix's sandboxed builders deliberately withhold — and configuration
  # fails. Upstream master has since fixed this in
  # pkgs/development/libraries/opencv/4.x.nix by pointing the variable at the
  # libcuda.so stub shipped inside cudart. Mirror that one-line fix here via
  # an appended cmake flag rather than borrowing the whole attribute from the
  # bleeding-edge input (which would drag in unrelated pin drift), so CUDA
  # builds keep working unmodified. The flag is inert on non-cuda hosts.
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
