{
  config,
  lib,
  osConfig,
  pkgs,
  self,
  ...
}:
let
  cfg = config.programs.pi-coding-agent;

  jsonFormat = pkgs.formats.json { };

  # The curated command manifest is shared with the opencode integration via
  # lib/ai-assets.nix. Pi's equivalent of OpenCode custom commands is a
  # prompt template: the same files are delivered under <configDir>/prompts,
  # where Pi exposes them as /<name> slash commands. They are passed through
  # as-is; front matter keys Pi does not know are ignored with a warning, and
  # OpenCode-specific placeholder syntax degrades gracefully rather than
  # erroring. Accepted consequence: commands whose parameterisation depends
  # on OpenCode substitution features lose those features under Pi, and Pi's
  # own $1/$ARGUMENTS syntax is honoured where the source bodies happen to
  # use it.
  commandFiles = lib.mapAttrs' (
    name: source: lib.nameValuePair "${cfg.configDir}/prompts/${name}.md" { inherit source; }
  ) (self.lib.ai-assets.commands pkgs);

  # Normalise programs.mcp.servers for Pi's user-level mcp.json using the
  # same Home Manager helpers the claude-code integration uses: addType
  # stamps stdio/http, and wrapEnvFilesCommand renders { file = …; } env
  # references into wrapper scripts, since Pi has no file-reference syntax.
  transformedMcpServers = lib.mapAttrs (
    name: server:
    lib.hm.mcp.transformMcpServer {
      inherit server;
      extraTransforms = [
        lib.hm.mcp.addType
        (lib.hm.mcp.wrapEnvFilesCommand { inherit name pkgs; })
      ];
    }
  ) config.programs.mcp.servers;

  # Pi restricts mcp.json server names to letters, digits, underscore and
  # hyphen; fail loudly rather than letting Pi silently skip an entry.
  invalidServerNames = lib.filterAttrs (
    name: _: builtins.match "[A-Za-z0-9_-]+" name == null
  ) transformedMcpServers;

  # Mirrors the provider block in the opencode module: the local
  # halogen-flash-server (services.halogen-flash-server) publishes an
  # OpenAI-compatible API on loopback with no auth of its own — the network
  # is the access control, so no apiKey is set. The context window and output
  # caps match the server's HALOGEN_CTX (YaRN factor 2); raising them would
  # only produce hard rejections past the server's limit, as with opencode.
  halogenBaseUrl = "http://127.0.0.1:11435/v1";
  halogenModelId = "halogen-qwen4-35b-a3b";
in
{
  imports = with self.homeManagerModules; [
    agent-context
    mcp
    skills
  ];

  options.programs.pi-coding-agent.enableMcpIntegration = lib.mkOption {
    type = lib.types.bool;
    default = false;
    description = ''
      Whether to integrate {option}`programs.mcp.servers` into Pi's
      user-level {file}`mcp.json`.

      Note: the Pi CLI rewrites mcp.json at runtime (enabling or disabling
      servers via /mcp persists back to the defining file); declared values
      take precedence again on the next Home Manager activation.
    '';
  };

  config = {
    assertions = [
      {
        assertion = invalidServerNames == { };
        message =
          "programs.mcp.servers keys must consist of letters, digits, '_' and '-' for Pi's mcp.json; offending: "
          + lib.concatStringsSep ", " (lib.attrNames invalidServerNames);
      }
    ];

    home.file = lib.mkMerge [
      (lib.mkIf (cfg.enableMcpIntegration && config.programs.mcp.enable) {
        "${cfg.configDir}/mcp.json".source = jsonFormat.generate "pi-coding-agent-mcp.json" {
          mcpServers = transformedMcpServers;
        };
      })

      commandFiles
    ];

    programs.pi-coding-agent = {
      enable = true;

      # The upstream option is nullable and defaults to null, which would
      # install nothing; pin the packaged CLI explicitly, as the opencode
      # module does for its package.
      package = pkgs.pi-coding-agent;

      # Explicitly declarative settings.json: with the upstream default of
      # false, activation regenerates the file wholesale, reclaiming any
      # runtime edits (e.g. via /settings). Stated openly so the posture is
      # visible to future maintainers rather than inherited implicitly.
      mutableSettings = false;

      # MCP servers, skills, agents and context are declared centrally in
      # home-manager-modules/{mcp,skills,agent-context} and distributed
      # through the enable*Integration options, exactly as for the opencode
      # and claude-code peers.
      enableContextIntegration = true;
      enableMcpIntegration = true;
      enableSkillIntegration = true;

      # Deliberate omissions, unlike the opencode and claude-code peers:
      #   - ai-agents: Pi ships without sub-agents/personas by design, so
      #     enableAgentIntegration is not wired.
      #   - agent-permissions: Pi has no permission allow/ask/deny engine —
      #     its tools run with the process permissions and project trust only
      #     gates resource loading — so enablePermissionIntegration is not
      #     wired. OS-level containment for agent sessions continues to come
      #     from ai-jail in the shared `ai` module set.

      models = {
        providers.halogen-server = {
          name = "halogen-server";
          baseUrl = halogenBaseUrl;
          api = "openai-completions";
          models = [
            {
              id = halogenModelId;
              name = halogenModelId;
              # Modalities mirror the opencode provider's input list.
              input = [
                "text"
                "image"
              ];
              contextWindow = 524288;
              maxTokens = 65536;
            }
          ];
        };
      };

      # Restrict model selection to the locally served model on missingno
      # (the host that runs services.halogen-flash-server) — the closest Pi
      # analogue of the opencode deny/allow provider policy. enabledModels
      # governs startup selection and cycling, so other providers stay
      # reachable if named explicitly. On every other host the list is
      # absent, leaving all models selectable, matching opencode there.
      settings = lib.optionalAttrs (osConfig.networking.hostName == "missingno") {
        enabledModels = [ halogenModelId ];
      };
    };
  };
}
