{
  description = "NixOS/Darwin configurations";

  inputs = {
    agenix = {
      inputs.nixpkgs.follows = "nixpkgs";
      url = "github:ryantm/agenix";
    };

    # AI-agent sandbox (bubblewrap + Landlock + seccomp); upstream reviewed at
    # 363561c86f07 (GPL-3.0-only), its dev-only inputs fold onto ours where shared.
    ai-jail = {
      inputs = {
        flake-utils.follows = "flake-utils";
        nixpkgs.follows = "nixpkgs";
        pre-commit-hooks.follows = "git-hooks";
        rust-overlay.follows = "rust-overlay";
      };
      url = "github:akitaonrails/ai-jail";
    };

    bleeding-edge.url = "github:nixos/nixpkgs";

    crane.url = "github:ipetkov/crane";

    devshell = {
      inputs.nixpkgs.follows = "nixpkgs";
      url = "github:numtide/devshell";
    };

    direnv-instant = {
      inputs = {
        flake-parts.follows = "flake-parts";
        nixpkgs.follows = "nixpkgs";
      };
      url = "github:Mic92/direnv-instant";
    };

    disko = {
      inputs.nixpkgs.follows = "nixpkgs";
      url = "github:nix-community/disko";
    };

    flake-compat = {
      flake = false;
      url = "github:edolstra/flake-compat";
    };

    flake-parts.url = "github:hercules-ci/flake-parts";

    flake-utils = {
      inputs.systems.follows = "systems";
      url = "github:numtide/flake-utils";
    };

    git-hooks = {
      inputs = {
        flake-compat.follows = "flake-compat";
        nixpkgs.follows = "nixpkgs";
      };
      url = "github:cachix/git-hooks.nix";
    };

    home-manager = {
      inputs.nixpkgs.follows = "nixpkgs";
      url = "github:nix-community/home-manager";
    };

    impermanence = {
      inputs = {
        home-manager.follows = "home-manager";
        nixpkgs.follows = "nixpkgs";
      };
      url = "github:nix-community/impermanence";
    };

    ironbar = {
      inputs = {
        crane.follows = "crane";
        flake-compat.follows = "flake-compat";
        nixpkgs.follows = "nixpkgs";
      };
      url = "github:JakeStanger/ironbar";
    };

    lanzaboote = {
      inputs = {
        crane.follows = "crane";
        nixpkgs.follows = "nixpkgs";
        pre-commit.follows = "git-hooks";
        rust-overlay.follows = "rust-overlay";
      };
      url = "github:nix-community/lanzaboote";
    };

    lib-aggregate = {
      inputs = {
        flake-utils.follows = "flake-utils";
        nixpkgs-lib.follows = "nixpkgs";
      };
      url = "github:nix-community/lib-aggregate";
    };

    lix = {
      inputs = {
        flake-compat.follows = "flake-compat";
        # Deliberately followed despite being "wrong": overriding lix's pinned
        # testing nixpkgs would populate a mass of old nixpkgs store paths, and
        # lix itself only uses these for testing against our pinned version.
        nix_2_18.follows = "nixpkgs";
        nixpkgs.follows = "nixpkgs";
        nixpkgs-regression.follows = "nixpkgs";
        pre-commit-hooks.follows = "git-hooks";
      };
      url = "git+https://git.lix.systems/lix-project/lix?ref=refs/tags/2.96.0";
    };

    # Upstream has no tagged releases, so pin to a commit SHA rather than
    # track the moving main branch.
    microvm = {
      inputs.nixpkgs.follows = "nixpkgs";
      url = "github:microvm-nix/microvm.nix/b3d2faec8b67921d5ddbd424c52bef040f5d17d7";
    };

    nix-darwin = {
      inputs.nixpkgs.follows = "nixpkgs";
      url = "github:lnl7/nix-darwin/master";
    };

    nix-github-actions = {
      inputs.nixpkgs.follows = "nixpkgs";
      url = "github:nix-community/nix-github-actions";
    };

    nix-minecraft = {
      inputs = {
        flake-compat.follows = "flake-compat";
        nixpkgs.follows = "nixpkgs";
        systems.follows = "systems";
      };
      url = "github:Infinidoge/nix-minecraft";
    };

    nix-monitored = {
      inputs.nixpkgs.follows = "nixpkgs";
      url = "github:ners/nix-monitored";
    };

    nix-topology = {
      inputs = {
        flake-parts.follows = "flake-parts";
        nixpkgs.follows = "nixpkgs";
      };
      url = "github:oddlama/nix-topology";
    };

    nixbot = {
      inputs.nixpkgs.follows = "nixpkgs";
      url = "github:Mic92/nixbot";
    };

    nixos-generators = {
      inputs.nixpkgs.follows = "nixpkgs";
      url = "github:nix-community/nixos-generators";
    };

    nixos-hardware = {
      inputs.nixpkgs.follows = "nixpkgs";
      url = "github:NixOS/nixos-hardware/master";
    };

    nixos-raspberrypi = {
      inputs = {
        flake-compat.follows = "flake-compat";
        nixpkgs.follows = "nixpkgs";
      };
      url = "github:nvmd/nixos-raspberrypi/develop";
    };

    nixos-wsl = {
      inputs = {
        flake-compat.follows = "flake-compat";
        nixpkgs.follows = "nixpkgs";
      };
      url = "github:nix-community/NixOS-WSL";
    };

    nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";

    nixpkgs-wayland = {
      inputs = {
        flake-compat.follows = "flake-compat";
        lib-aggregate.follows = "lib-aggregate";
        nixpkgs.follows = "nixpkgs";
      };
      url = "github:nix-community/nixpkgs-wayland";
    };

    nixvim = {
      inputs = {
        flake-parts.follows = "flake-parts";
        nixpkgs.follows = "nixpkgs";
        systems.follows = "systems";
      };
      url = "github:nix-community/nixvim/main";
    };

    nur = {
      inputs = {
        flake-parts.follows = "flake-parts";
        nixpkgs.follows = "nixpkgs";
      };
      url = "github:nix-community/NUR";
    };

    nuschtos-modules = {
      inputs = {
        flake-utils.follows = "flake-utils";
        nixpkgs.follows = "nixpkgs";
      };
      url = "github:NuschtOS/nixos-modules";
    };

    plasma-manager = {
      inputs = {
        home-manager.follows = "home-manager";
        nixpkgs.follows = "nixpkgs";
      };
      url = "github:nix-community/plasma-manager";
    };

    rust-overlay = {
      inputs.nixpkgs.follows = "nixpkgs";
      url = "github:oxalica/rust-overlay";
    };

    stable.url = "github:nixos/nixpkgs/release-26.11";

    stylix = {
      inputs = {
        flake-parts.follows = "flake-parts";
        nixpkgs.follows = "nixpkgs";
        nur.follows = "nur";
        systems.follows = "systems";
      };
      url = "github:danth/stylix";
    };

    systems.url = "github:nix-systems/default";

    terranix = {
      inputs = {
        flake-parts.follows = "flake-parts";
        nixpkgs.follows = "nixpkgs";
        systems.follows = "systems";
      };
      url = "github:terranix/terranix";
    };

    # Wazuh agent package + NixOS modules (nealfennimore/wazuh-nixos).
    # CACHE ALIGNMENT (owner decision 2026-12-31, superseding the initial
    # plain nixpkgs-follows): the upstream Cachix closures were built by
    # THEIR CI against THEIR OWN flake.lock's nixpkgs pin, and derivation
    # paths — hence cache hits — require the identical nixpkgs evaluation
    # environment. Empirically (2026-12-31), consuming the input without
    # follows resolved wazuh's nixpkgs to the LIVE nixos-unstable tip rather
    # than to the rev its own lockfile pins — so the alignment is made
    # EXPLICIT instead: wazuh-nixpkgs below freezes the rev its flake.lock
    # carries (0ae2bc1419c3f345984c2629e72e7a631820fa4d at the time of
    # writing) and wazuh follows it. MAINTENANCE RULE: whenever the wazuh
    # input is bumped, re-read the new revision's flake.lock and move
    # wazuh-nixpkgs to match, or the cache silently stops hitting (source
    # builds resume). Cost accepted: a second nixpkgs instantiation in the
    # input graph. flake-utils still follows (pure build tooling — cannot
    # affect package derivation paths).
    wazuh = {
      inputs = {
        flake-utils.follows = "flake-utils";
        nixpkgs.follows = "wazuh-nixpkgs";
      };
      url = "github:nealfennimore/wazuh-nixos";
    };

    # Frozen nixpkgs rev for the wazuh input ONLY — see the cache-alignment
    # note above; not a general pin (the fleet's own nixpkgs stays the root
    # `nixpkgs` input).
    wazuh-nixpkgs.url = "github:NixOS/nixpkgs/0ae2bc1419c3f345984c2629e72e7a631820fa4d";
  };

  outputs =
    { self, flake-utils, ... }:
    let
      inherit (self.inputs.nixpkgs) lib;
      inherit (lib) recursiveUpdate;

      standard-outputs = {
        # Common/consistent values to be consumed by the flake
        common = import ./common { inherit self; };

        githubActions = self.inputs.nix-github-actions.lib.mkGithubMatrix {
          # TODO:
          # re-introduce darwin packages
          # nixosConfigurations for all suitable hosts
          #
          # Expose each git hook as its own matrix entry (via `gitHooksChecks`)
          # so the git-hooks workflow runs every hook as a separate x86_64-linux
          # job instead of one combined check.
          checks = lib.getAttrs [ "x86_64-linux" ] self.gitHooksChecks;
        };

        homeManagerModules = builtins.foldl' (
          accumulator: module:
          recursiveUpdate {
            ${module} =
              args@{
                config,
                darwinConfig ? { },
                lib,
                modulesPath,
                nixosConfig ? { },
                options,
                osConfig,
                pkgs,
                self,
                specialArgs,
                ...
              }:
              import ./home-manager-modules/${module} (
                {
                  inherit
                    config
                    darwinConfig
                    lib
                    modulesPath
                    nixosConfig
                    options
                    osConfig
                    pkgs
                    self
                    specialArgs
                    ;
                }
                // args
              );
          } accumulator
        ) { } self.common.home-manager-modules;

        # Useful functions to use throughout the flake
        lib = import ./lib { inherit self; };

        # System modules for system consumption
        nixosModules = builtins.foldl' (
          accumulator: module:
          recursiveUpdate {
            ${module} =
              args@{
                config,
                lib,
                modulesPath,
                options,
                pkgs,
                self,
                specialArgs,
                ...
              }:
              import ./modules/${module} (
                {
                  inherit
                    config
                    lib
                    modulesPath
                    options
                    pkgs
                    self
                    specialArgs
                    ;
                }
                // args
              );
          } accumulator
        ) { } self.common.nixos-modules;

        options = self.outputs.lib.options.declarations;

        # Overlays for when stuff really doesn't fit in the round hole
        overlays = import ./overlays { inherit self; };

        secrets = import ./secrets { inherit self; };

        # System configurations
        nixosConfigurations = import ./linux { inherit self; };
        darwinConfigurations = import ./darwin { inherit self; };
      };

      # Systems we want to wrap all outputs below in. This is split into
      # two segments; those items inside the flake-utils block and those not.
      # The flake-utils block will automatically generate the <system>
      # sub-properties for all exposed elements as per: https://nixos.wiki/wiki/Flakes#Output_schema
      flake-utils-output = flake-utils.lib.eachSystem standard-outputs.common.config.defaultSystems (
        system:
        let
          pkgs = import self.inputs.nixpkgs {
            inherit system;
            config = self.common.nixpkgs-config;
            overlays = with self.inputs; [
              nix-topology.overlays.default
              devshell.overlays.default
            ];
          };

          # The set of git hooks this repository enforces. Bound here so the
          # exact same definitions can be reused both as the single combined
          # `checks.git-hooks` derivation and as individual per-hook
          # derivations (see `gitHooksChecks`) that feed the GitHub Actions
          # matrix.
          gitHooks = {
            # Builtin hooks
            actionlint.enable = true;
            conform.enable = true;
            deadnix = {
              enable = true;
              settings.edit = true;
            };
            nixfmt = {
              enable = true;
              package = pkgs.nixfmt;
            };
            prettier = {
              enable = true;
              settings = {
                ignore-path = [ self.packages.${system}.prettierignore ];
                write = true;
              };
            };

            typos = {
              enable = true;
              settings = {
                binary = false;
                exclude = "*.age";
                ignored-words = [
                  "Adge"
                  # ISO 3166-1 alpha-2 codes used verbatim by the
                  # nginx-geo country table (Faroe Islands, Åland).
                  "AX"
                  "FO"
                  "ags"
                  # Grafana MCP tool name `analyze_loki_labels`, quoted
                  # verbatim by the post-deploy-validation skill.
                  "analyze"
                  "analyzer"
                  "Analyzers"
                  "authorization"
                  "authorize"
                  "authorized"
                  "authorizes"
                  "authorizing"
                  "ba"
                  "browseable"
                  "catalog"
                  "center"
                  "centered"
                  "certifi"
                  "characterized"
                  "chili"
                  "coreutil"
                  "crypted"
                  "customizable"
                  "customize"
                  "defenses"
                  "donut"
                  "dota"
                  "ede"
                  "flor"
                  "Flor"
                  "gastly"
                  "Gastly"
                  "hass"
                  "HSA"
                  "initialize"
                  "initialized"
                  "Iy"
                  "licence"
                  "maximize"
                  "minimize"
                  "modeling"
                  "modelling"
                  "ND"
                  "no"
                  "noice"
                  "noo"
                  "normalization"
                  "Normalizations"
                  "Normalized"
                  "normalizer"
                  "optimisation"
                  "optimise"
                  "optimiser"
                  "optimization"
                  "optimize"
                  "optimizer"
                  "organization"
                  "organizations"
                  "organize"
                  "Ot"
                  "personalization"
                  "Pn"
                  "prioritize"
                  "RANDOMIZE"
                  "Randomized"
                  "Recognize"
                  "recognized"
                  "sanitize"
                  "SART"
                  "Serialization"
                  "serialize"
                  "strat"
                  "synchronized"
                  "Synchronized"
                  "SYNOPSYS"
                  "UE"
                  "utilization"
                  "Utilization"
                  "wih"
                ];
                locale = "en-au";
              };
            };

            # Custom hooks
            # Local commits must only ever see staged filenames: prek
            # stashes unstaged WIP during hook runs, so whole-repo fix-mode
            # collided deterministically with pending changes. CI semantics
            # are preserved because the flake-check derivation passes the
            # full exported tree as filenames. statix fix accepts a single
            # target, so fan out per *.nix file.
            statix-write = {
              enable = true;
              name = "Statix Write";
              entry = "${pkgs.writeShellScript "statix-write" ''
                rc=0
                for f in "$@"; do
                  case "$f" in
                    *.nix) "${pkgs.statix}/bin/statix" fix "$f" || rc=1 ;;
                  esac
                done
                exit "$rc"
              ''}";
              language = "system";
              pass_filenames = true;
            };

            trufflehog-verified = {
              enable = true;
              name = "Trufflehog Search";
              entry = "${pkgs.trufflehog}/bin/trufflehog git file://. --since-commit HEAD --only-verified --fail";
              language = "system";
              pass_filenames = false;
            };
          };

          # Expose every hook as its own `run` derivation so CI can build (and
          # thereby execute) each one in isolation rather than only as one
          # combined check. The attribute name matches the hook id, e.g.
          # `actionlint` or `statix-write`.
          gitHooksChecks = lib.mapAttrs (
            name: hook:
            self.inputs.git-hooks.lib.${system}.run {
              src = self;
              hooks = {
                ${name} = hook;
              };
            }
          ) gitHooks;
        in
        {
          # Space in which exposed derivations can be ran via
          # nix run .#foo - handy in the future for stuff like deploying
          # via terraform or automation tasks that are relatively
          # procedural
          apps = import ./apps { inherit self pkgs; };

          checks = {
            # authelia-auth = import ./tests/authelia-auth.nix { inherit pkgs self; };

            headscale-declarative = import ./tests/headscale-declarative.nix {
              inherit pkgs self;
            };
            headscale-integration = import ./tests/headscale-integration.nix {
              inherit pkgs self;
            };

            git-hooks = self.inputs.git-hooks.lib.${system}.run {
              src = self;
              hooks = gitHooks;
            };
          }
          // lib.optionalAttrs pkgs.stdenv.hostPlatform.isLinux {
            # Anubis gateway fleet checks — reactivated after the orphaning
            # cleanup 6c6435d1 had merely commented them out. VM tests need a
            # Linux runner, so they gate identically to bedrock-connect.
            anubis-integration = import ./tests/anubis-integration.nix {
              inherit pkgs self;
            };
            anubis-proxy = import ./tests/anubis-proxy.nix {
              inherit pkgs self;
            };

            # BedrockConnect is deliberately Linux-only (see the
            # otherSkipNonLinux note in packages/default.nix), so this VM
            # test can only evaluate on Linux; gating keeps flake checks
            # alive on the darwin systems in defaultSystems. aarch64-linux
            # evaluates but the NetherNet natives remain unexercised
            # there — only x86_64-linux has a verified run.
            bedrock-connect-integration = import ./tests/bedrock-connect-integration.nix {
              inherit pkgs self;
            };

            # Jailed OpenCode serve daemon wiring test. Stubbed packages
            # keep it hermetic; real-package behaviour is verified on-host.
            opencode-serve-jail = import ./tests/opencode-serve-jail.nix {
              inherit pkgs self;
            };
          };

          # Per-hook derivations (one per git hook) consumed by
          # `githubActions.matrix` so each hook runs as its own isolated CI job.
          inherit gitHooksChecks;

          # Shell environments (applied to both nix develop and nix-shell via
          # shell.nix in top level directory)
          devShells.default = pkgs.devshell.mkShell {
            devshell.startup.git-hooks.text = self.checks.${system}.git-hooks.shellHook;

            name = "nix-config";

            packages = with pkgs; [
              actionlint
              conform
              deadnix
              git-cliff
              nixfmt
              prettier
              statix
              trufflehog
              typos
            ];
          };

          # Formatter option for `nix fmt` - redundant via checks but nice to have
          formatter = pkgs.nixfmt;

          # Locally defined packages for flake consumption or consumption
          # on the nur via: pkgs.nur.repos.JayRovacsek if utilising the nur overlay
          # (all systems in this flake apply this opinion via the common.modules)
          # construct
          packages = import ./packages { inherit self pkgs; };

          topology = import self.inputs.nix-topology {
            inherit pkgs;
            modules = [ self.common.topology ];
          };
        }
      );
    in
    flake-utils-output // standard-outputs;
}
