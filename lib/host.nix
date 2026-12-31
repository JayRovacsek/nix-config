{ self }:
let

  # Wrap common boilerplate for system definitions into a single function.
  # package-set should be an attr akin to:
  # {
  #   identifier = "ARCH-FAMILY-IDENTIFIER"
  #   pkgs = NIXPKGS;
  #   system = NIXPKGS-IDENTIFIER
  # }
  #
  # As an example for unstable x86_64 linux:
  # {
  #   identifier = "x86_64-linux-unstable"
  #   pkgs = NIXPKGS;
  #   system = "x86_64-linux"
  # }
  #
  # Name should refer to what folder the system lives in within the hosts
  # folder (and commonly applied as that system's hostname etc)
  # system-builder should be a function to build a system such as
  # pkgs.lib.nixosSystem
  # or from nix-darwin:
  # pkgs.lib.darwinSystem

  extend-host =
    cfg: name:
    let
      modules = [ ../hosts/${name} ];
      specialArgs = {
        inherit self;
      };
    in
    cfg.extendModules {
      inherit
        modules
        specialArgs
        ;
    };

  extend-host-as-container =
    cfg: name:
    (extend-host cfg name).extendModules {
      modules = [ self.nixosModules.build-container-shim ];
    };

  # Microvm analogue of extend-host-as-container (same rationale: a guest
  # has no physical boot disk, so the standalone exposure stands down the
  # boot assertions via the microvm build shim; on dragonite the RUNNING
  # guest is the adapter's nested microvm.vms.<name> evaluation, this
  # registration only gives the guest first-class-host status for topology,
  # CI eval and build-vm experimentation).
  extend-host-as-microvm =
    cfg: name:
    (extend-host cfg name).extendModules {
      modules = [ self.nixosModules.build-microvm-shim ];
    };

  make-host =
    package-set: name: system-builder:
    let
      base = make-minimal-host package-set system-builder;
    in
    extend-host base name;

  make-minimal-host =
    package-set: system-builder:
    let
      inherit (package-set) identifier pkgs;
      inherit (package-set.stdenv.hostPlatform) system;
      modules = self.common.modules.${identifier};
      specialArgs = {
        inherit self;
      };
    in
    system-builder {
      inherit
        modules
        pkgs
        specialArgs
        system
        ;
    };

  make-minimal-microvm =
    package-set: system-builder:
    let
      inherit (package-set) identifier pkgs;
      inherit (package-set.stdenv.hostPlatform) system;
      modules = self.common.minimal-modules.${identifier};
      specialArgs = {
        inherit self;
      };
    in
    system-builder {
      inherit
        modules
        pkgs
        specialArgs
        system
        ;
    };

  make-microvm =
    package-set: name: system-builder:
    let
      base = make-minimal-microvm package-set system-builder;
    in
    extend-microvm base name;

  extend-microvm = base: name: base.extendModules { modules = [ ../hosts/${name} ]; };

in
{
  inherit
    extend-host
    extend-host-as-container
    extend-host-as-microvm
    extend-microvm
    make-host
    make-minimal-host
    make-microvm
    make-minimal-microvm
    ;
}
