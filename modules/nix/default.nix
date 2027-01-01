{
  config,
  pkgs,
  ...
}:
{
  nix = {
    distributedBuilds = (builtins.length config.nix.buildMachines) != 0;

    gc = {
      automatic = true;
      options = "--delete-older-than 7d";
    };

    settings = {
      allow-import-from-derivation = true;
      auto-optimise-store = pkgs.stdenv.hostPlatform.isLinux;
      builders-use-substitutes = true;
      experimental-features = [
        "nix-command"
        "flakes"
      ];
      http-connections = 0;
      sandbox = true;
      substituters = [
        "https://nixos-raspberrypi.cachix.org"
        "https://cache.nixos-cuda.org"
        "https://nix-community.cachix.org"
        "https://binarycache.rovacsek.com"
        # wazuh-nixos upstream CI closures (README "Use the binary cache").
        # Hits are structural only while flake.nix's wazuh-nixpkgs frozen-rev
        # follows matches the nixpkgs rev the upstream lockfile pins — see the
        # CACHE POSTURE note in modules/wazuh-server.
        "https://wazuh.cachix.org"
      ];
      trusted-public-keys = [
        "nixos-raspberrypi.cachix.org-1:4iMO9LXa8BqhU+Rpg6LQKiGa2lsNh/j2oiYLNOQ5sPI="
        "cache.nixos-cuda.org:74DUi4Ye579gUqzH4ziL9IyiJBlDpMRn9MBN8oNan9M="
        "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs="
        "binarycache.rovacsek.com:xhZ1vkz2OQdHK/ex2ByA2GeziZoehrNHJCeMo7Afvr8="
        "wazuh.cachix.org-1:NflEnqc62gXNPSzRtdOmuzDyfGK7yrTc6C2znraX3B8="
      ];
      trusted-users = [
        "@wheel"
        "builder"
      ];
    };
  };
}
