{
  lib,
  osConfig,
  pkgs,
  self,
  ...
}:
let
  # The curated command manifest lives in lib/ai-assets.nix, shared with the
  # pi-coding-agent integration (where the same files are delivered as Pi
  # prompt templates) so the two deliveries cannot drift.
  commands = self.lib.ai-assets.commands pkgs;

  # Commands are linked via `xdg.configFile` rather than
  # `programs.opencode.commands`: Home Manager only symlinks those when the
  # value is a real Nix path (`lib.isPath`), and a packaged artefact such as
  # `"${wshobson-agents}/share/commands/x.md"` is a store-path *string*, which
  # would otherwise be written as inline file content. The `xdg.configFile`
  # file type accepts store-path strings, so it links them.
  commandFiles = lib.mapAttrs' (
    name: source: lib.nameValuePair "opencode/commands/${name}.md" { inherit source; }
  ) commands;
in
{
  imports = with self.homeManagerModules; [
    agent-context
    agent-permissions
    ai-agents
    mcp
    skills
  ];

  xdg.configFile = commandFiles;

  programs.opencode = {
    enable = true;

    package = pkgs.opencode;

    # MCP servers, skills, agents, context and permissions are declared
    # centrally in
    # home-manager-modules/{mcp,skills,ai-agents,agent-context,agent-permissions}.
    enableAgentIntegration = true;
    enableContextIntegration = true;
    enableMcpIntegration = true;
    enablePermissionIntegration = true;
    enableSkillIntegration = true;

    settings = {
      plugin = [
      ];

      # Auto-compact once the conversation reaches 75% of the context window:
      # `buffer` is the share kept *free* (default "15%" compacts at 85% full),
      # so "25%" starts compaction at 75% of limit.context (~393k of 512k).
      compaction = {
        auto = true;
        buffer = "25%";
      };

      # Always define the local provider so it stays available on every host.
      provider = {
        # Served by services.halogen-flash-server (modules/halogen-flash-server),
        # which publishes the OpenAI-compatible API on hostAddress:hostPort.
        # TODO: Correct this to leverage common config options, expose only over tailscale or alike
        halogen-server = {
          npm = "@ai-sdk/openai-compatible";
          name = "halogen-server";
          options = {
            baseURL = "http://127.0.0.1:11435/v1";
          };
          models = {
            # https://huggingface.co/peonist-ai/halogen-qwen4-35b-a3b-ht4
            # (derived from Qwen/Qwen4-35B-A3B, native 1M context)
            # curl -sS http://localhost:11435/v1/models | jq -r '.data[].id'
            "halogen-qwen4-35b-a3b" = {
              name = "halogen-qwen4-35b-a3b";
              limit = {
                # 512k, matching the server's HALOGEN_CTX (see
                # options/modules/halogen-flash-server). The model's native
                # context is 1M, but the server is configured for 524,288
                # (YaRN factor 2); raising this beyond the server's limit
                # would only produce hard rejections past 262k.
                context = 524288;
                output = 65536;
              };
              modalities = {
                input = [
                  "text"
                  "image"
                ];
                output = [ "text" ];
              };
            };
          };
        };
      };

      # Restrict opencode to only the locally served provider, but only on
      # missingno (the host that runs services.halogen-flash-server): deny
      # every provider, then allow halogen-server back. On every other host the
      # list is empty, so all providers stay available.
      policies = lib.optionals (osConfig.networking.hostName == "missingno") [
        {
          action = "provider.use";
          resource = "*";
          effect = "deny";
        }
        {
          action = "provider.use";
          resource = "halogen-server";
          effect = "allow";
        }
      ];

      lsp.nixd = {
        command = [ "${pkgs.nixd}/bin/nixd" ];
        extensions = [ ".nix" ];
        configuration.nixd = {
          formatting.command = [ "nixfmt" ];
          options.enable = true;
        };
      };
    };
  };
}
