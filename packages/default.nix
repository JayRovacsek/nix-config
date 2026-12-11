{ self, pkgs }:
let
  inherit (pkgs) lib system callPackage;
  inherit (lib) recursiveUpdate mapAttrs;
  inherit (self.inputs) terranix;
  inherit (self.common)
    dotnet-packages
    images
    go-packages
    python-packages
    resource-packages
    rust-packages
    shell-packages
    text-packages
    tofu-stacks
    ;
  inherit (self.lib) merge;

  dotnet = builtins.foldl' (
    accumulator: package:
    recursiveUpdate {
      ${package} = callPackage ./dotnet/${package} { };
    } accumulator
  ) { } dotnet-packages;

  go = builtins.foldl' (
    accumulator: package: recursiveUpdate { ${package} = callPackage ./go/${package} { }; } accumulator
  ) { } go-packages;

  # bedrock-connect consumes a pinned GitHub release fat jar fetched in a
  # let-block (`src = null`), which nix-update cannot see, so version bumps
  # must be done by hand. Its only consumer is the Linux server module; it
  # stays excluded off-Linux deliberately even though temurin-jre-bin-21 now
  # offers darwin builds.
  otherSkipNonLinux = lib.optionals (!pkgs.stdenv.hostPlatform.isLinux) [
    "bedrock-connect"
  ];

  other = builtins.foldl' (
    accumulator: package:
    recursiveUpdate {
      # Inject `self` via the callPackage scope so strict functions that don't
      # declare it (and lack `...`) aren't passed an unexpected argument.
      ${package} = lib.callPackageWith (pkgs // { inherit self; }) ./other/${package} { };
    } accumulator
  ) { } (lib.subtractLists otherSkipNonLinux (builtins.attrNames (builtins.readDir ./other)));

  python = builtins.foldl' (
    accumulator: package:
    recursiveUpdate {
      ${package} = callPackage ./python/${package} {
        inherit self;
        inherit pkgs;
      };
    } accumulator
  ) { } python-packages;

  rust = builtins.foldl' (
    accumulator: package:
    recursiveUpdate { ${package} = callPackage ./rust/${package} { }; } accumulator
  ) { } rust-packages;

  shell = builtins.foldl' (
    accumulator: package:
    recursiveUpdate {
      ${package} = callPackage ./shell/${package} { inherit self; };
    } accumulator
  ) { } shell-packages;

  text = builtins.foldl' (
    accumulator: package:
    recursiveUpdate {
      ${package} = callPackage ./text/${package} { inherit self; };
    } accumulator
  ) { } text-packages;

  tofu = mapAttrs (
    name: _:
    terranix.lib.terranixConfiguration {
      inherit system;
      modules = [
        {
          config._module.args = {
            inherit self system;
          };
        }
        ./terranix/${name}
      ];
    }
  ) tofu-stacks;

  resources = builtins.foldl' (
    accumulator: package:
    recursiveUpdate {
      ${package} = callPackage ./resources/${package} { };
    } accumulator
  ) { } resource-packages;

  packages = merge [
    dotnet
    go
    (builtins.removeAttrs images [
      "aarch64"
      "amazon"
      "linode"
      "configurations"
    ])
    other
    python
    resources
    rust
    shell
    text
    tofu
    { inherit (self.inputs.disko.packages.${system}) disko disko-install; }
    { }
  ];

in
packages
