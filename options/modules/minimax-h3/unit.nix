# Pure constructor of the systemd unit fragment for the resident
# MiniMax-H3 generator, adapted faithfully from .tmp/h3-plan/nix/service.nix.
# Split out from ./default.nix so the evaluation checks can assert the unit
# shape against the REAL wrapper derivation without pulling in the NixOS
# option machinery.
#
# House-style precedents consulted:
#   - modules/halogen-flash-server/default.nix (module import + service enable)
#   - options/modules/halogen-flash-server/default.nix (validation oneshot,
#     loopback/firewall assertions, resource-contention guards)
#   - modules/llama-cpp/default.nix (ROCm wiring; retirement consequences
#     catalogued in REPORT.md)
{
  lib,

  # The wrapper derivation whose /bin/minimax-h3-server is ExecStart'd.
  package,

  # Input manifest root (ConditionPathExists gate) and output workspace
  # (WorkingDirectory + the only ReadWritePaths entry).
  modelsDir,
  denoiserFile,
  outputsDir,

  # Memory-ceiling knob. ADVISORY BY DEFAULT: the host's 128 GiB budget is
  # shared with services.halogen-flash-server, so no ceiling is emitted
  # unless the operator supplies a MEASURED value via the corresponding
  # services.minimax-h3 option. Rely on the server's
  # --weight-residency-ttl so unloaded weights free RAM between jobs.
  memoryCeilingMiB ? null,
  ...
}:
let
  serviceConfig = {
    Type = "simple";
    ExecStart = "${package}/bin/minimax-h3-server";
    Restart = "on-failure";
    RestartSec = 5;

    # Jobs are cancelled hard on stop; in-flight generations are lost. This
    # is accepted behaviour for a resident single-slot renderer; document
    # it to consumers instead of buffering forever.
    KillSignal = "SIGTERM";
    TimeoutStopSec = 30;

    WorkingDirectory = outputsDir;

    # Minimal hardening in the spirit of neighbouring units. State/output
    # paths are the only writable locations required.
    NoNewPrivileges = true;
    ProtectSystem = "strict";
    ProtectKernelTunables = true;
    ProtectControlGroups = true;
    ReadWritePaths = [ outputsDir ];
  }
  // lib.optionalAttrs (memoryCeilingMiB != null) {
    MemoryMax = "${toString memoryCeilingMiB}M";
  };
in
{
  description = "MiniMax-H3 resident video generation server (stable-diffusion.cpp sd-server)";
  wantedBy = [ "multi-user.target" ];
  after = [ "local-fs.target" ];

  # Section-correct placement (NixOS maps these to their real units):
  #   * startLimit* belong to [Unit], NOT [Service] — as top-level
  #     service attributes here they land in the right section; misplacing
  #     them previously meant systemd ignored the burst cap and restarted a
  #     dying sd-server every 5s indefinitely (live-diagnosed).
  #   * ConditionPathExists belongs to [Unit] via unitConfig: refuse to
  #     start until the frozen denoiser exists on disk. If /srv/storage
  #     must be mounted before generation attempts, extend `after` above
  #     with the relevant remote-fs/target units.
  startLimitIntervalSec = 60;
  startLimitBurst = 3;
  unitConfig = {
    ConditionPathExists = [
      "${modelsDir}/${denoiserFile}"
    ];
  };

  # No Environment entries baked in: the repository's amd-gpu module owns
  # HSA_OVERRIDE_GFX_VERSION, and any GPU-selector plumbing belongs to the
  # host configuration, not this fragment.

  inherit serviceConfig;
}
