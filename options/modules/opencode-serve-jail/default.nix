# Option declarations for services.opencode-serve-jail: a headless, always-on
# OpenCode server sandboxed by ai-jail (open-yolo posture: --network plus a
# config-level default-allow permission base with a curated shell deny list;
# NOTE: --auto is NOT a valid opencode-2.4.4 serve flag — yolo parity
# rides the generated config's permission base instead), bound to host
# loopback and fronted to the tailnet ONLY via `tailscale serve` (HTTPS at the
# domain root, funnel off, never public). Implementation lives in
# ../../../modules/opencode-serve-jail — declarations only here, per the
# repo's options-space policy.
{
  config,
  lib,
  pkgs,
  ...
}:
{
  options.services.opencode-serve-jail = {
    enable = lib.mkEnableOption "the jailed OpenCode serve daemon";

    aiJailPackage = lib.mkOption {
      type = lib.types.package;
      default = config.programs.ai-jail.package;
      defaultText = lib.literalExpression "config.programs.ai-jail.package";
      description = ''
        The ai-jail package used to sandbox the server. Taken from the
        system-wide ai-jail module so daemon and interactive wrappers cannot
        drift onto different pinned revisions.
      '';
    };

    dataDir = lib.mkOption {
      type = lib.types.path;
      default = "/var/lib/opencode-serve";
      description = ''
        Persistent home of the service user (systemd StateDirectory). Holds
        the generated opencode config (.config/opencode/opencode.jsonc), the
        default workspace, and — via ai-jail's default opencode state
        sharing — the sessions database (.local/share/opencode). Must NOT
        sit under an impermanence root; missingno currently does not.
      '';
    };

    extraAiJailArgs = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = ''
        Extra ai-jail sandbox flags appended before the harness command
        (e.g. [ "--audit-log" "/var/log/opencode-serve/audit.log" ]).
        NOTE: --publish-port and --forward-port are refused by ai-jail
        alongside --network; they belong to the filtered-egress ai-jail
        variant, not this option's happy path.
      '';
    };

    extraOpenCodeArgs = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = ''
        Extra arguments appended to the opencode invocation (e.g. [ "--cors"
        "https://app.example.com" ]). Placed after the serve flags.
      '';
    };

    hostnameBind = lib.mkOption {
      type = lib.types.str;
      default = "127.0.0.1";
      description = ''
        Address opencode serve binds INSIDE the jail. With the --network
        posture the jail shares the host loopback, so this is effectively the
        host loopback bind; ingress is intentionally tailnet-only via
        tailscale serve. An assertion in the implementation module accepts
        only literal loopback addresses (127.x.y.z, ::1 or localhost);
        binding wider would expose the agent API on every network the
        host joins.
      '';
    };

    inferenceBaseUrl = lib.mkOption {
      type = lib.types.str;
      default = "http://127.0.0.1:11435/v1";
      description = ''
        OpenAI-compatible base URL of the inference endpoint published to the
        jailed opencode as the halogen-server provider. Default mirrors the
        halogen-flash-server deployment on missingno and the provider block
        in home-manager-modules/opencode (kept in sync manually until the
        translation is factored into lib/ — tracked follow-up).
      '';
    };

    inferenceModelId = lib.mkOption {
      type = lib.types.str;
      default = "halogen-qwen4-35b-a3b";
      description = "Model id advertised under the halogen-server provider.";
    };

    opencodePackage = lib.mkOption {
      type = lib.types.package;
      default = pkgs.opencode;
      defaultText = "pkgs.opencode";
      description = ''
        The opencode package whose `serve` subcommand runs in the jail.
        Must be OpenCode 2.x (serve/pair surface); override if the nixpkgs
        pin lags.
      '';
    };

    passwordFile = lib.mkOption {
      type = lib.types.nullOr lib.types.path;
      default = null;
      description = ''
        Path to a dotenv-style file containing the single line
        OPENCODE_PASSWORD=<secret> — typically an agenix secret path
        (config.age.secrets.<name>.path), per the dragonwilds-server
        precedent. Required when enabled: without a fixed password opencode
        regenerates one on every start and every paired mobile session
        breaks. Delivered via ai-jail --env-from-file so it never lands in
        the unit environment or journal. Rotating the file and rebuilding
        signs out all paired devices: the password doubles as the
        session-authentication secret upstream, so rotation invalidates
        issued sessions.
      '';
    };

    port = lib.mkOption {
      type = lib.types.port;
      default = 4096;
      description = ''
        Loopback port opencode serve binds inside the jail. Explicit and
        stable rather than relying on opencode choosing an ephemeral
        channel port per start; this is the target of the tailscale serve
        handler. No firewall rule is needed or created: loopback is not
        firewalled, and tailscaled carries the tailnet ingress itself.
      '';
    };

    tailscaleServe = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = ''
          Manage a `tailscale serve` HTTPS handler fronting the loopback
          port to the tailnet (https://<node>.<tailnet>.ts.net, root path —
          path prefixes break mobile pairing (reported in the opencode
          issue tracker, #66520)). Never enables funnel: tailnet-only by
          construction. Requires the tailscale client (assertion).
        '';
      };

      httpsPort = lib.mkOption {
        type = lib.types.port;
        default = 8443;
        description = "Tailnet-facing HTTPS port of the serve handler.";
      };
    };

    workspaceDir = lib.mkOption {
      type = lib.types.nullOr lib.types.path;
      default = null;
      description = ''
        Project directory handed to the agent (its write blast radius per
        ai-jail's threat model). Defaults to <dataDir>/workspace. Point it
        at a real checkout only if that is the intent — the daemon then
        edits those files under the config's automatic-approval permission
        base bounded by the curated deny list.
      '';
    };
  };
}
