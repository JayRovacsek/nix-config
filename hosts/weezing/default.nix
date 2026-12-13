{ self, ... }:
{
  imports = with self.nixosModules; [
    agenix
    container-guest
    tdarr
    time
    timesyncd
  ];

  networking.hostName = "weezing";

  system.stateVersion = "26.05";

  # Inventory-fed user/group declaration (oddish pattern: hosts/oddish/default.nix).
  # The media group arrives wholesale from services.media.groups (gid + membership);
  # the tdarr service user arrives from services.tdarr.users, augmented host-side
  # with the GPU device groups the goldeen guest carries likewise. Merges
  # additively with the upstream module's auto-created tdarr user; should the eval
  # gates surface a scalar collision, resolve it WITHOUT mkForce and report how.
  #
  # agenix IS imported despite secrets being a documented follow-up: container-guest
  # pulls in modules/ssh, which declares age.* options that only resolve once the
  # agenix option set is loaded (the eval gate caught the omission). This mirrors
  # the sibling CUDA-container guests (goldeen); dedicated weezing secret material
  # still awaits the auth-posture follow-up.
  users = {
    inherit (self.common.config.services.media) groups;
    users = {
      tdarr = self.common.config.services.tdarr.users.tdarr // {
        extraGroups = [
          "video"
          "render"
        ];
      };
    };
  };
}
