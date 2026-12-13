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
  # the inventory carries service-account identity, whereas device-group membership
  # follows the node that owns the GPU, so the tdarr service user (from
  # services.tdarr.users) is augmented host-side with the GPU device groups the
  # goldeen guest carries likewise, merging additively with the upstream module's
  # auto-created user. A scalar collision between the two definitions must be
  # resolved additively — mkForce would mask the diagnosis rather than fix it.
  #
  # agenix IS imported despite secrets being a documented follow-up: container-guest
  # pulls in modules/ssh, which assigns age.* options that only exist once the
  # agenix module's declarations are loaded (the eval gate caught the omission).
  # This mirrors the sibling CUDA-container guests (goldeen); dedicated weezing
  # secret material still awaits the auth-posture follow-up.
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
