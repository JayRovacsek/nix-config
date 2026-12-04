{ self, ... }:
{
  imports = with self.nixosModules; [
    agenix
    alloy
    container-guest
    jellyfin
    nix-topology
    time
    timesyncd
  ];

  networking.hostName = "goldeen";

  system.stateVersion = "26.05";

  # The jellyfin module runs the service as this user with group "media";
  # neither is created by the module itself, so both are declared here
  # (mirrors the values dragonite carried before the move).
  users = {
    groups.media = {
      gid = 10002;
      members = [ "jellyfin" ];
    };
    users.jellyfin = {
      createHome = false;
      description = "User account generated for running a specific service";
      extraGroups = [
        "video"
        "render"
      ];
      group = "media";
      isSystemUser = true;
      uid = 998;
    };
  };
}
