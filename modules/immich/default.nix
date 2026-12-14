{
  config,
  lib,
  pkgs,
  ...
}:
let
  # Gate mirrors modules/jellyfin/default.nix:20 and modules/tdarr/default.nix:13 —
  # a cuda-support nixpkgs gets the GPU escape hatches; a CPU-only host keeps
  # the upstream defaults.
  gpuAccelNeeded = pkgs.config.cudaSupport or false;
in
{
  services.immich = {
    enable = true;

    # GPU transcoding: nixpkgs' immich bundles jellyfin-ffmpeg (nvenc via
    # the container's cudaSupport). The module derives DeviceAllow and
    # PrivateDevices from this list (same pattern as modules/jellyfin);
    # the container's DeviceAllow already opens the cgroup gate and its
    # bindMounts expose the nodes. LD_LIBRARY_PATH lets ffmpeg dlopen the
    # driver userspace from /run/opengl-driver. Both are mkIf-gated on
    # cuda-support so CPU-only hosts keep sane upstream defaults.
    accelerationDevices = lib.mkIf gpuAccelNeeded [
      "/dev/nvidia0"
      "/dev/nvidiactl"
      "/dev/nvidia-uvm"
      "/dev/nvidia-uvm-tools"
      "/dev/nvidia-modeset"
    ];
    environment.LD_LIBRARY_PATH = lib.mkIf gpuAccelNeeded "/run/opengl-driver/lib";

    # Unix-socket postgres (module defaults): peer auth, so no DB password
    # secret is needed. Coexists with the existing MySQL.
    database.enable = true;

    # Own redis instance; nextcloud's instance stays untouched.
    redis.enable = true;

    # Reuse model: this share holds only Immich's own assets (thumbnails,
    # encoded videos). Nextcloud photos are consumed in place via external
    # libraries (added through the admin UI, pointing at
    # /srv/nextcloud/<user>/files) - nothing is copied.
    mediaLocation = "/srv/immich";

    # Face detection runs on CPU: nixpkgs' immich-ml packages onnxruntime
    # without a CUDA execution provider, so GPU inference is unavailable
    # (the Docker images ship a separate CUDA build).
    machine-learning.enable = true;

    host = "";
    port = 2283;
    openFirewall = true;
  };

  # External library files are owned by the nextcloud user; grant the
  # server unit group access so it can read them in place. Uploads are
  # disabled per-user via the admin UI toggle (no config-file key exists).
  # Entry gated on nextcloud being enabled, since its supplementary group
  # only then exists; the redis binding stays independent of nextcloud.
  systemd.services.immich-server.serviceConfig.SupplementaryGroups = lib.mkForce (
    lib.optionals config.services.nextcloud.enable [ "nextcloud" ]
    ++ lib.optionals config.services.immich.redis.enable [
      config.services.redis.servers.immich.group
    ]
  );
}
