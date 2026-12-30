{
  pkgs,
  lib,
  # osConfig,
  ...
}:
{
  nixpkgs = {
    config.permittedInsecurePackages = [
      "electron-36.9.5"
      "qtwebengine-5.15.19"
    ];
  };

  home.packages =
    (lib.optionals pkgs.stdenv.hostPlatform.isLinux (
      with pkgs;
      [
        brave

        jellyfin-media-player

        # Productivity
        gimp

        # Communication
        signal-desktop
      ]
    ))
    ++ (lib.optionals pkgs.stdenv.hostPlatform.isDarwin [

    ]);
}
