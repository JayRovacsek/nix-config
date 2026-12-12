# Eval-and-build test for the shared ai-agents materialisation module.
#
# Exercises all three value classifications (store path string, real Nix
# path, inline content), the integration toggle gating on both delivery
# branches, and the key charset assertion. The builder verifies front
# matter normalisation and exact body bytes against known fixtures.
#
# Run manually from the repository root with:
#   nix build --impure --expr '
#     let
#       f = builtins.getFlake "git+file:///home/jay/dev/personal/nix-config";
#     in
#     import ./tests/ai-agents-materialisation.nix {
#       pkgs = f.inputs.nixpkgs.legacyPackages.x86_64-linux;
#     }'
{
  pkgs,
  ...
}:
let
  inherit (pkgs) lib;

  # Stand-ins for Home Manager core options the module assigns to.
  stubModule = {
    options.assertions = lib.mkOption {
      type = lib.types.listOf (
        lib.types.submodule (_: {
          options = {
            assertion = lib.mkOption { type = lib.types.bool; };
            message = lib.mkOption { type = lib.types.str; };
          };
        })
      );
      default = [ ];
    };
    options.programs.claude-code.agentsDir = lib.mkOption {
      # Mirrors the real upstream option type (nullOr path); a derivation
      # assignment type-checks against it via coercion.
      type = lib.types.nullOr lib.types.path;
      default = null;
    };
    options.xdg = lib.mkOption {
      type = lib.types.submodule (_: {
        options.configFile = lib.mkOption {
          type = lib.types.attrsOf lib.types.anything;
          default = { };
        };
      });
    };
  };

  # Served from a package-style store path string, exercising the file
  # classification and the model pin stripping.
  fixtureAgent = pkgs.writeTextFile {
    name = "fixture-agent";
    text = ''
      ---
      description: Fixture agent served from a store path string.
      model: anthropic/claude-should-be-stripped
      ---

      Fixture body.
    '';
  };

  agentsModule = {
    programs.ai-agents = {
      enable = true;
      agents = {
        alpha-store = "${fixtureAgent}";
        beta-local = ../home-manager-modules/ai-agents/agents/product-manager.md;
        gamma-inline = ''
          ---
          description: Inline fixture content.
          ---

          Inline body.
        '';
      };
    };
  };

  togglesOn = {
    programs.claude-code.enableAgentIntegration = true;
    programs.opencode.enableAgentIntegration = true;
  };

  evaluate =
    extra:
    lib.evalModules {
      modules = [
        ../options/home-manager-modules/ai-agents
        stubModule
        agentsModule
      ]
      ++ extra;
      specialArgs = { inherit pkgs; };
    };

  evaluated = evaluate [ togglesOn ];
  cfg = evaluated.config;
  bundle = cfg.programs.ai-agents.materialisedPackage;

  # Toggling integrations off must silence both delivery branches.
  evaluatedOff = evaluate [ ];

  # An out-of-charset key must produce a failing assertion in the merged
  # configuration (the Home Manager graph enforces assertions at eval time;
  # this test checks the guard logic itself, independent of enforcement).
  invalidKeyCase = lib.evalModules {
    modules = [
      ../options/home-manager-modules/ai-agents
      stubModule
      {
        programs.ai-agents = {
          enable = true;
          agents."BAD KEY" = ''
            ---
            description: Invalid key fixture.
            ---
            Body.
          '';
        };
      }
    ];
    specialArgs = { inherit pkgs; };
  };

  productSource = ../home-manager-modules/ai-agents/agents/product-manager.md;
in
builtins.seq
  (lib.assertMsg (
    cfg.programs.claude-code.agentsDir != null
  ) "agentsDir not wired when integration enabled")
  (
    builtins.seq
      (lib.assertMsg (
        evaluatedOff.config.programs.claude-code.agentsDir == null
        && evaluatedOff.config.xdg.configFile == { }
      ) "delivery branches leaked while integrations disabled")
      (
        builtins.seq
          (lib.assertMsg (
            (lib.any (a: !a.assertion) invalidKeyCase.config.assertions)
            && lib.all (a: a.assertion) cfg.assertions
          ) "assertion guards mismatch: invalid key must fail, valid corpus must pass")
          (
            pkgs.runCommand "ai-agents-materialisation-test"
              {
                bundleOut = bundle;
                nativeBuildInputs = [
                  pkgs.coreutils
                  pkgs.gnused
                  pkgs.gnugrep
                ];
              }
              (''
                set -euo pipefail
                bundle="$bundleOut"
                product='${productSource}'

                fail() { echo "FAIL: $1" >&2; exit 1; }

                [ "$(ls "$bundle" | wc -l)" -eq 3 ] || fail "expected 3 materialised files"

                check_head() { # check_head <file> <key>
                  [ "$(sed -n '1p' "$bundle/$1")" = "---" ] || fail "$1: opening fence"
                  [ "$(sed -n '2p' "$bundle/$1")" = "name: $2" ] || fail "$1: name line"
                  [ "$(sed -n '3p' "$bundle/$1")" = "mode: all" ] || fail "$1: mode line"
                  grep -q '^description:' "$bundle/$1" || fail "$1: description missing"
                }

                close_of() { grep -n -x -- '---' "$1" | sed -n '2p' | cut -d: -f1; }
                body_of() { tail -n +"$(( $(close_of "$1") + 1 ))" "$1" | sha1sum | cut -d' ' -f1; }

                check_head alpha-store.md alpha-store
                check_head beta-local.md beta-local
                check_head gamma-inline.md gamma-inline

                # model pins stripped from the store-string fixture
                [ "$(grep -c '^model:' "$bundle/alpha-store.md" || true)" = "0" ] || fail "alpha-store: model pin survived"

                # store-string fixture body preserved exactly
                want_fixture_body=$(printf '%s\n%s\n' "" "Fixture body." | sha1sum | cut -d' ' -f1)
                [ "$(body_of "$bundle/alpha-store.md")" = "$want_fixture_body" ] || fail "alpha-store: body changed"

                # local path fixture body preserved exactly against the source file
                [ "$(body_of "$bundle/beta-local.md")" = "$(body_of "$product")" ] || fail "beta-local: body diverged from source"

                # inline fixture rewritten to the exact canonical bytes,
                # compared as full-file hashes so trailing-newline fidelity is
                # part of the contract (command substitution would mask it)
                want_gamma=$(printf '%s\n' "---" "name: gamma-inline" "mode: all" "description: Inline fixture content." "---" "" "Inline body." | sha1sum | cut -d' ' -f1)
                got_gamma=$(sha1sum < "$bundle/gamma-inline.md" | cut -d' ' -f1)
                [ "$got_gamma" = "$want_gamma" ] || fail "gamma-inline: canonical bytes mismatch"

                echo "ai-agents materialisation test passed"
                cat "$bundle/gamma-inline.md" > "$out"
              '')
          )
      )
  )
