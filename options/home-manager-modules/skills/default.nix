{ config, lib, ... }:
let
  inherit (lib)
    literalExpression
    mkEnableOption
    mkIf
    mkOption
    types
    ;

  cfg = config.programs.skills;
  inherit (config.programs) claude-code opencode pi-coding-agent;

  mkIntegrationOption =
    name:
    mkOption {
      type = types.bool;
      default = false;
      description = ''
        Whether to integrate the skills from {option}`programs.skills.skills`
        into {option}`programs.${name}.skills`.

        Note: Skills defined in {option}`programs.skills.skills` are merged
        with {option}`programs.${name}.skills`.
      '';
    };

  # Pi discovers skills as directories containing SKILL.md under its agent
  # directory, so inline content cannot be delivered through the symlink
  # branch below; classify offenders up front instead of degrading silently.
  invalidPiSkillValues = lib.filterAttrs (
    _: value: builtins.typeOf value != "path" && !lib.hasPrefix "/nix/store/" (lib.toString value)
  ) cfg.skills;
in
{
  options.programs = {
    skills = {
      enable = mkEnableOption "skills";

      skills = mkOption {
        type = types.attrsOf (
          types.oneOf [
            types.lines
            types.path
            types.str
          ]
        );
        default = { };
        example = literalExpression ''
          {
            my-skill = ./skills/my-skill;
            inline-skill = '''
              ---
              name: inline-skill
              description: An inline skill
              ---
              Do the thing.
            ''';
          }
        '';
        description = ''
          Skills shared between agents, keyed by skill directory name.

          Each value is either inline content, a path to a file or a path to
          a directory (including Nix store paths, for example a skill
          directory from a package).
        '';
      };
    };

    claude-code.enableSkillIntegration = mkIntegrationOption "claude-code";

    opencode.enableSkillIntegration = mkIntegrationOption "opencode";

    # Unlike opencode and claude-code, the upstream programs.pi-coding-agent
    # Home Manager module has no skills option, so the shared skills are
    # materialised as symlinks under the agent's skill discovery directory
    # (<configDir>/skills/<name>); Pi auto-discovers any directory containing
    # SKILL.md there. Only path-like values can be delivered this way (real
    # Nix paths or store path strings); an assertion rejects inline-content
    # values when the integration is enabled. The configDir option is
    # declared by the upstream module, which Home Manager imports by default.
    pi-coding-agent.enableSkillIntegration = mkOption {
      type = types.bool;
      default = false;
      description = ''
        Whether to distribute the skills from {option}`programs.skills.skills`
        to {option}`programs.pi-coding-agent`.

        Delivery is via symlinks under the Pi agent directory's skill
        discovery location ({file}`<configDir>/skills/<name>`), not through a
        {option}`programs.pi-coding-agent.skills` option (which does not
        exist upstream). Skill values must therefore be real Nix paths or
        store path strings pointing at skill directories; inline content is
        rejected by an assertion.
      '';
    };
  };

  config = mkIf cfg.enable {
    programs = {
      claude-code.skills = mkIf claude-code.enableSkillIntegration cfg.skills;
      opencode.skills = mkIf opencode.enableSkillIntegration cfg.skills;
    };

    home.file = mkIf pi-coding-agent.enableSkillIntegration (
      lib.mapAttrs' (
        name: value:
        lib.nameValuePair "${pi-coding-agent.configDir}/skills/${name}" {
          source = value;
        }
      ) cfg.skills
    );

    assertions = [
      {
        assertion = !pi-coding-agent.enableSkillIntegration || invalidPiSkillValues == { };
        message =
          "programs.skills.skills values delivered to pi-coding-agent must be "
          + "skill directories (Nix paths or store path strings); Pi discovers "
          + "SKILL.md per directory and cannot load inline content; offending: "
          + lib.concatStringsSep ", " (lib.attrNames invalidPiSkillValues);
      }
    ];
  };
}
