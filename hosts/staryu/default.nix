{ self, ... }:
{
  imports = with self.nixosModules; [
    agenix
    alloy
    container-guest
    firefox-syncserver
    nix-topology
    time
    timesyncd
  ];

  networking.hostName = "staryu";

  system.stateVersion = "26.05";
}
