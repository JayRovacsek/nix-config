# Eval test for the pi-coding-agent Home Manager integration.
#
# Exercises two layers:
#   1. The pi-coding-agent branches of the shared agent-context and skills
#      option modules: flag gating, skill symlink materialisation under
#      <configDir>/skills, and no regression for the claude-code/opencode
#      consumers.
#   2. The pi-coding-agent module itself: mcp.json generation from
#      programs.mcp.servers (with the rea platform guard and name-charset
#      assertion), prompt-template distribution from the shared
#      lib/ai-assets manifest, the halogen provider schema in models.json,
#      and the missingno-only enabledModels restriction.
#
# Packaged collections are stood in for by plain store-path strings, so
# evaluation never forces a build; jsonFormat.generate is captured to real
# store files so mcp.json content can be inspected.
#
# Run manually from the repository root with:
#   nix build --impure --expr '
#     let
#       f = builtins.getFlake "/home/jay/dev/personal/nix-config";
#     in
#     import ./tests/pi-coding-agent-integration.nix {
#       pkgs = f.inputs.nixpkgs.legacyPackages.x86_64-linux;
#       hmSource = f.inputs.home-manager.outPath;
#     }'
{
  pkgs,
  hmSource,
  ...
}:
let
  inherit (pkgs) lib;

  # ---- fixtures -------------------------------------------------------------

  # Deterministic fakes: plain strings stand in for package collections so
  # nothing is built and no derivation is forced.
  fakeWshobson = "/nix/store/ffffffffffffffff-wshobson-agents";
  fakeSuperpowers = "/nix/store/1111111111111111-superpowers";
  fakeRea = "/nix/store/2222222222222222-rea";

  # Minimal `self` the integration modules consume: the shared command
  # manifest plus the three data modules the pi module imports. (fakeSelf.lib
  # is the flake's lib surface used by the modules; the `lib` special arg
  # below is the full nixpkgs lib they destructure.)
  fakeSelf = lib.fix (self: {
    lib = {
      ai-assets = import ../lib/ai-assets.nix { inherit self; };
    };
    homeManagerModules = {
      agent-context = import ../home-manager-modules/agent-context/default.nix;
      mcp = import ../home-manager-modules/mcp/default.nix;
      skills = import ../home-manager-modules/skills/default.nix;
    };
    packages = {
      x86_64-linux = {
        anthropic-skills = "/nix/store/aaaaaaaaaaaaaaa-anthropic-skills";
        dbt-agent-skills = "/nix/store/bbbbbbbbbbbbbbbbb-dbt-agent-skills";
        rea = fakeRea;
        superpowers = fakeSuperpowers;
        wshobson-agents = fakeWshobson;
      };
    };
  });

  # The Home Manager helpers the pi module leans on, layered onto nixpkgs'
  # lib. meta.availableOn is flattened to false so the x86_64-only rea
  # entries drop out deterministically on every host platform. NB: the
  # override is global to every module seeing this lib — revisit if the
  # shared mcp module gains platform-conditional servers beyond rea.
  libExt = pkgs.lib // {
    hm.mcp = import "${hmSource}/modules/lib/mcp.nix" { inherit (pkgs) lib; };
    meta = pkgs.lib.meta // {
      availableOn = _platform: _pkg: false;
    };
  };

  # Real nixpkgs with the MCP server packages spoofed (they may only exist
  # in alternate package sets) and json.generate captured to store files so
  # the test can read mcp.json back.
  pkgsTest = pkgs // {
    context7-mcp = "/nix/store/eeeeeeeeeeeeeeee-context7-mcp";
    firefox-devtools-mcp = "/nix/store/iiiiiiiiiiiiiiii-firefox-devtools-mcp";
    mcp-grafana = "/nix/store/ddddddddddddddddd-mcp-grafana";
    mcp-nixos = "/nix/store/cccccccccccccccc-mcp-nixos";
    formats = pkgs.formats // {
      json = _: {
        generate = name: value: builtins.toFile name (builtins.toJSON value);
        type = lib.types.anything;
      };
    };
  };

  # Stand-ins for the Home Manager core and peer-consumer options the shared
  # modules and the pi module assign to. The `key` option absorbs the stable
  # dedupe keys the data modules set at module root.
  coreStubs = {
    options = {
      key = lib.mkOption { type = lib.types.anything; };
      assertions = lib.mkOption {
        type = lib.types.listOf lib.types.anything;
        default = [ ];
      };
      home.file = lib.mkOption {
        type = lib.types.attrsOf lib.types.anything;
        default = { };
      };
      programs = {
        claude-code = {
          agentsDir = lib.mkOption {
            type = lib.types.nullOr lib.types.path;
            default = null;
          };
          context = lib.mkOption {
            type = lib.types.anything;
            default = "";
          };
          skills = lib.mkOption {
            type = lib.types.attrsOf lib.types.anything;
            default = { };
          };
        };
        mcp = {
          enable = lib.mkEnableOption "mcp";
          servers = lib.mkOption {
            type = lib.types.attrsOf lib.types.anything;
            default = { };
          };
        };
        opencode = {
          context = lib.mkOption {
            type = lib.types.anything;
            default = "";
          };
          skills = lib.mkOption {
            type = lib.types.attrsOf lib.types.anything;
            default = { };
          };
        };
        pi-coding-agent = {
          configDir = lib.mkOption {
            type = lib.types.str;
            default = "/home/test/.pi/agent";
          };
          context = lib.mkOption {
            type = lib.types.anything;
            default = "";
          };
          enable = lib.mkEnableOption "pi-coding-agent";
          models = lib.mkOption {
            type = lib.types.attrsOf lib.types.anything;
            default = { };
          };
          package = lib.mkOption {
            type = lib.types.anything;
            default = null;
          };
          mutableSettings = lib.mkOption {
            type = lib.types.bool;
            default = false;
          };
          settings = lib.mkOption {
            type = lib.types.attrsOf lib.types.anything;
            default = { };
          };
        };
      };
    };
  };

  specialArgs =
    hostname:
    lib.recursiveUpdate
      {
        osConfig.networking.hostName = hostname;
        pkgs = pkgsTest;
        self = fakeSelf;
      }
      {
        lib = libExt;
      };

  configDir = "/home/test/.pi/agent";

  # ---- group A: shared option modules --------------------------------------

  sharedAssets = {
    programs.agent-context = {
      enable = true;
      context = "SHARED-CONTEXT";
    };
    programs.skills = {
      enable = true;
      skills = {
        alpha-store = "${fakeWshobson}/share/skills/alpha-store";
        # A real directory is fine as a value; assertions below only probe
        # key presence for path-typed entries to avoid forcing store copies.
        beta-local = ../home-manager-modules/skills/skills/git-commit;
      };
    };
  };

  piTogglesOn = {
    programs.pi-coding-agent = {
      enableContextIntegration = true;
      enableSkillIntegration = true;
    };
  };

  peerTogglesOn = {
    programs.claude-code = {
      enableContextIntegration = true;
      enableSkillIntegration = true;
    };
    programs.opencode = {
      enableContextIntegration = true;
      enableSkillIntegration = true;
    };
  };

  evaluateShared =
    extra:
    lib.evalModules {
      modules = [
        ../options/home-manager-modules/agent-context
        ../options/home-manager-modules/skills
        coreStubs
        sharedAssets
        peerTogglesOn
      ]
      ++ extra;
      specialArgs = specialArgs "test-host";
    };

  sharedOn = evaluateShared [ piTogglesOn ];
  sharedOff = evaluateShared [ ];
  sharedCfg = sharedOn.config;
  sharedCfgOff = sharedOff.config;

  # ---- group B: the pi module end-to-end -----------------------------------

  evaluatePi =
    hostname: extra:
    lib.evalModules {
      modules = [
        ../home-manager-modules/pi-coding-agent/default.nix
        coreStubs
      ]
      ++ extra;
      specialArgs = specialArgs hostname;
    };

  piMissingno = (evaluatePi "missingno" [ ]).config;
  piElsewhere = (evaluatePi "gastly" [ ]).config;

  # A server name violating Pi's [A-Za-z0-9_-]+ charset must trip the
  # module's assertion rather than slip through to a silently skipped entry.
  invalidNameCase =
    (evaluatePi "missingno" [
      {
        programs.mcp.servers."bad.name!" = {
          command = "/nix/store/3333333333333333-bad-server";
        };
      }
    ]).config;

  mcpDoc = builtins.fromJSON (
    builtins.readFile "${piMissingno.home.file."${configDir}/mcp.json".source}"
  );
  expectedServers = {
    context7 = {
      command = "/nix/store/eeeeeeeeeeeeeeee-context7-mcp/bin/context7-mcp";
      type = "stdio";
    };
    firefox-devtools = {
      command = "/nix/store/iiiiiiiiiiiiiiii-firefox-devtools-mcp/bin/firefox-devtools-mcp";
      type = "stdio";
    };
    grafana = {
      command = "/nix/store/ddddddddddddddddd-mcp-grafana/bin/mcp-grafana";
      type = "stdio";
    };
    nixos = {
      command = "/nix/store/cccccccccccccccc-mcp-nixos/bin/mcp-nixos";
      type = "stdio";
    };
  };

  halogenModelId = "halogen-qwen4-35b-a3b";

  promptSample = {
    name = "brainstorm";
    source = "${fakeSuperpowers}/share/commands/brainstorm.md";
  };
  promptSamples = [
    {
      name = "ai-assistant";
      source = "${fakeWshobson}/share/commands/llm-application-dev__ai-assistant.md";
    }
    {
      name = "verify-receipt";
      source = "${fakeWshobson}/share/commands/protect-mcp__verify-receipt.md";
    }
    promptSample
  ];

  # ---- assertions -----------------------------------------------------------

  checks = [
    # Group A: pi branches of the shared option modules.
    (sharedCfg.programs.pi-coding-agent.context == "SHARED-CONTEXT")
    (sharedCfg.home.file ? "${configDir}/skills/alpha-store")
    (
      sharedCfg.home.file.${"${configDir}/skills/alpha-store"}.source
      == "${fakeWshobson}/share/skills/alpha-store"
    )
    (sharedCfg.home.file ? "${configDir}/skills/beta-local")
    # Regression guard: peer consumers keep their existing wiring.
    (sharedCfg.programs.claude-code.context == "SHARED-CONTEXT")
    (sharedCfg.programs.opencode.context == "SHARED-CONTEXT")
    (sharedCfg.programs.claude-code.skills ? "alpha-store")
    (sharedCfg.programs.opencode.skills ? "beta-local")
    # Flags off must silence every pi delivery branch.
    (sharedCfgOff.programs.pi-coding-agent.context == "")
    (sharedCfgOff.home.file == { })

    # Group B: the pi module.
    piMissingno.programs.pi-coding-agent.enable
    (piMissingno.programs.pi-coding-agent.package != null)
    # Non-vacuous: the module must contribute at least one assertion, and all
    # of them must hold; the negative case below proves the charset gate
    # actually fails on offending names.
    (lib.length piMissingno.assertions > 0)
    (lib.all (a: a.assertion) piMissingno.assertions)
    (lib.any (a: !a.assertion) invalidNameCase.assertions)
    # Context arrives from the shared agent-context module.
    (lib.hasInfix "# Repository Guidelines" piMissingno.programs.pi-coding-agent.context)
    # Skills symlinks land under <configDir>/skills.
    (piMissingno.home.file ? "${configDir}/skills/working-with-nix")
    (piMissingno.home.file ? "${configDir}/skills/backend-development-api-design-principles")
    (
      piMissingno.home.file.${"${configDir}/skills/backend-development-api-design-principles"}.source
      == "${fakeWshobson}/share/skills/backend-development-api-design-principles"
    )
    # Prompt templates from the shared manifest.
    (lib.all (
      p:
      piMissingno.home.file ? "${configDir}/prompts/${p.name}.md"
      && piMissingno.home.file.${"${configDir}/prompts/${p.name}.md"}.source == p.source
    ) promptSamples)
    # MCP: exactly the four stdio servers, rea excluded by the platform
    # guard, names conform to Pi's charset.
    (mcpDoc.mcpServers == expectedServers)
    (!(mcpDoc.mcpServers ? rea))
    # Halogen provider schema.
    (
      piMissingno.programs.pi-coding-agent.models.providers.halogen-server == {
        name = "halogen-server";
        baseUrl = "http://127.0.0.1:11435/v1";
        api = "openai-completions";
        models = [
          {
            id = halogenModelId;
            name = halogenModelId;
            input = [
              "text"
              "image"
            ];
            contextWindow = 524288;
            maxTokens = 65536;
          }
        ];
      }
    )
    # missingno restricts model cycling to the local model; other hosts do not.
    (piMissingno.programs.pi-coding-agent.settings.enabledModels == [ halogenModelId ])
    (piElsewhere.programs.pi-coding-agent.settings == { })
    (piElsewhere.home.file ? "${configDir}/prompts/${promptSample.name}.md")
  ];

  allPassed = lib.all (x: x) checks;
in
builtins.seq (lib.assertMsg allPassed "pi-coding-agent integration test: at least one check failed")
  (
    pkgs.runCommand "pi-coding-agent-integration-test" { } ''
      echo "pi-coding-agent integration test passed" > "$out"
    ''
  )
