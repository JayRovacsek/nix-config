{ config, lib, ... }:
let
  inherit (lib)
    mkEnableOption
    mkIf
    mkOption
    types
    ;

  cfg = config.programs.agent-context;
  inherit (config.programs) claude-code opencode pi-coding-agent;

  mkIntegrationOption =
    name:
    mkOption {
      type = types.bool;
      default = false;
      description = ''
        Whether to integrate {option}`programs.agent-context.context` into
        {option}`programs.${name}.context`.
      '';
    };
in
{
  options.programs = {
    agent-context = {
      enable = mkEnableOption "agent-context";

      context = mkOption {
        type = types.either types.lines types.path;
        default = "";
        description = ''
          Global instructions shared between coding assistants, either inline
          content or a path to a file.
        '';
      };
    };

    claude-code.enableContextIntegration = mkIntegrationOption "claude-code";

    opencode.enableContextIntegration = mkIntegrationOption "opencode";

    # Written to <configDir>/AGENTS.md by the upstream
    # programs.pi-coding-agent Home Manager module. The configDir option is
    # declared by that module, which Home Manager imports by default.
    pi-coding-agent.enableContextIntegration = mkIntegrationOption "pi-coding-agent";
  };

  config = mkIf cfg.enable {
    programs = {
      claude-code.context = mkIf claude-code.enableContextIntegration cfg.context;
      opencode.context = mkIf opencode.enableContextIntegration cfg.context;
      pi-coding-agent.context = mkIf pi-coding-agent.enableContextIntegration cfg.context;
    };
  };
}
