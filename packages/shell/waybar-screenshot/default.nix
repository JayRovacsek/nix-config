{
  stdenv,
  pkgs,
  lib,
  grim,
  slurp,
  wofi,
  wf-recorder,
  gawk,
  self,
  ...
}:
with lib;
let
  pname = "waybar-screenshot";
  version = "0.0.1";

  meta = {
    description = "A simple shell wrapper for record via wf-recorder or screenshotting via grim & slurp";
    platforms = self.lib.intersect-multiple-lists [
      grim.meta.platforms
      slurp.meta.platforms
      wofi.meta.platforms
      wf-recorder.meta.platforms
      gawk.meta.platforms
    ];
  };

  waybar-screenshot-wrapped = pkgs.writeShellScriptBin "waybar-screenshot" ''
    entries="󰄀 Screenshot\n Record"

    selected=$(echo -e $entries | ${wofi}/bin/wofi --width 250 --height 210 --dmenu --cache-file /dev/null --insensitive | ${gawk}/bin/awk '{print tolower($2)}')

    case $selected in
      screenshot)
        ${grim}/bin/grim -g "$(${slurp}/bin/slurp)";;
      record)
        ${wf-recorder}/bin/wf-recorder -g "$(${slurp}/bin/slurp)";;
    esac
  '';

  phases = [
    "installPhase"
    "fixupPhase"
  ];

in
stdenv.mkDerivation {
  inherit
    pname
    version
    meta
    phases
    ;

  buildInputs = [ waybar-screenshot-wrapped ];

  installPhase = ''
    mkdir -p $out/bin
    ln -s ${waybar-screenshot-wrapped}/bin/waybar-screenshot $out/bin
  '';
}
