{ self }:
let
  inherit (self.common.package-sets) x86_64-linux-unstable;
  inherit (self.common.system) unstable-system;
  inherit (self.nixosModules) disable-assertions oracle-image zsh;

  inherit (x86_64-linux-unstable) identifier pkgs;
  inherit (x86_64-linux-unstable.stdenv.hostPlatform) system;
  base = self.common.modules.${identifier};
  modules = base ++ [
    ../../hosts/ditto
    disable-assertions
    oracle-image
    zsh
  ];
  specialArgs = {
    inherit self;
  };

in
unstable-system {
  inherit
    system
    pkgs
    modules
    specialArgs
    ;
}
