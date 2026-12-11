{ self }:
let
  inherit (self.lib) merge;
  inherit (self.inputs) nixos-generators;

  rpi4 = import ./rpi4.nix { inherit self; };
  rpi5 = import ./rpi5.nix { inherit self; };

  # SD Installer Images / Configs
  aarch64 = import ./aarch64.nix { inherit self; };

  # Cloud Base Images
  amazon-cfg = import ./amazon.nix { inherit self; };
  linode-cfg = import ./linode.nix { inherit self; };
  oracle-cfg = import ./oracle.nix { inherit self; };

  amazon = nixos-generators.nixosGenerate {
    system = "x86_64-linux";
    modules = with self.nixosModules; [
      ../../hosts/ditto
      amazon-image
    ];
    specialArgs = {
      inherit self;
    };
    format = "amazon";
  };

  linode = nixos-generators.nixosGenerate {
    system = "x86_64-linux";
    modules = with self.nixosModules; [
      ../../hosts/ditto
      linode-image
    ];
    specialArgs = {
      inherit self;
    };
    format = "linode";
  };

  oracle-aarch64 = nixos-generators.nixosGenerate {
    system = "aarch64-linux";
    modules = with self.nixosModules; [
      ../../hosts/ditto
      oracle-image
    ];
    specialArgs = {
      inherit self;
    };
    format = "qcow";
  };

  oracle-x86_64 = nixos-generators.nixosGenerate {
    system = "x86_64-linux";
    modules = with self.nixosModules; [
      ../../hosts/ditto
      oracle-image
    ];
    specialArgs = {
      inherit self;
    };
    format = "qcow";
  };

  cfgs = {
    configurations = {
      amazon = amazon-cfg;
      linode = linode-cfg;
      oracle = oracle-cfg;
      inherit
        aarch64
        rpi4
        rpi5
        ;
    };
  };

  sd-images =
    builtins.map
      (image: {
        "${image.config.networking.hostName}-sdImage" = image.config.system.build.sdImage;
      })
      [
        aarch64
      ];

  images = {
    inherit
      aarch64
      amazon
      linode
      oracle-aarch64
      oracle-x86_64
      ;
  };

in
merge (
  [
    images
    cfgs
  ]
  ++ sd-images
)
