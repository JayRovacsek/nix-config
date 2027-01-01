# Eval-and-build test for the shared ai-agents materialisation module.
#
# Exercises all three value classifications (store path string, real Nix
# path, inline content), the integration toggle gating on both delivery
# branches, and the key charset assertion. The builder verifies front
# matter normalisation and exact body bytes against known fixtures.
#
# Also drives the REAL registration modules (home-manager-modules/
# {ai-agents,skills}) end to end: the curated fleets must land in the
# materialised package, the opencode xdg branch must carry the same
# bundle, every lifecycle skill must reach all three skills integration
# surfaces, and supplementary source-hygiene guards scan the new skill
# directories. Those evaluations resolve their package arguments through
# builtins.getFlake on this worktree (third-party collections only —
# eval-time derivation paths, no builds needed to assert wiring).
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

  # ---- Real-corpus distribution (Task 6) ------------------------------------
  # The cases above drive synthetic manifests; these drive the REAL
  # registration modules through the module system, so distribution must
  # flow through the same code path production consumers import:
  #
  #   * agents: the curated fleet lands in materialisedPackage and the
  #     opencode xdg branch (fixtures above already exercise the
  #     materialisation mechanics themselves);
  #   * skills: every lifecycle skill reaches all three integration
  #     surfaces declared by options/home-manager-modules/skills.
  #
  # Package arguments resolve through the flake's own outputs; only eval-time
  # derivation paths are needed for the wiring assertions. The flake side
  # resolves from committed git state while the module bodies themselves
  # resolve from worktree-relative paths — run from a clean worktree at the
  # committed HEAD for the strongest guarantee.

  realRepoFlake = builtins.getFlake "git+file:///home/jay/dev/personal/nix-config";

  realAiagentsEvaluated = lib.evalModules {
    modules = [
      ../options/home-manager-modules/ai-agents
      stubModule
      ../home-manager-modules/ai-agents/default.nix
      { programs.ai-agents.enable = true; }
      togglesOn
    ];
    specialArgs = {
      inherit pkgs;
      self = realRepoFlake;
    };
  };

  realAiCfg = realAiagentsEvaluated.config;
  realAiMaterialised = realAiCfg.programs.ai-agents.materialisedPackage;

  # Membership, not totals: the real corpus is larger than the fixtures.
  requiredAgentSlugs = [
    "fleet-validator"
    "nix-wizard"
  ];

  # The opencode branch must deliver the SAME bundle the fixtures consume —
  # every manifest key, every source pointing into the materialised package.
  realExpectedXDG = lib.mapAttrs' (
    slug: _:
    lib.nameValuePair "opencode/agents/${slug}.md" {
      source = "${realAiMaterialised}/${slug}.md";
    }
  ) realAiCfg.programs.ai-agents.agents;

  realAgentsFullyDistributed =
    lib.all (
      slug: builtins.elem slug (builtins.attrNames realAiCfg.programs.ai-agents.agents)
    ) requiredAgentSlugs
    && realAiCfg.xdg.configFile == realExpectedXDG
    && lib.all (a: a.assertion) realAiCfg.assertions;

  # Consumer-side stand-ins for the real skills module's assignments
  # (claude-code/opencode .skills, pi home.file keys, assertions). The
  # options.* assignments deliberately stay as repeated dotted paths rather
  # than a nested attrset: that mirrors how the real options modules and the
  # stubModule above declare things, and statix's repeated_keys hint (merge
  # into nesting) is a cosmetic reshuffle here — do not fold it naively.
  skillsConsumerStub = {
    options = {
      assertions = lib.mkOption {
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
      programs.claude-code.skills = lib.mkOption {
        type = lib.types.attrsOf lib.types.anything;
        default = { };
      };
      programs.opencode.skills = lib.mkOption {
        type = lib.types.attrsOf lib.types.anything;
        default = { };
      };
      # Mirrors the upstream option the real module reads for pi delivery.
      programs.pi-coding-agent.configDir = lib.mkOption {
        type = lib.types.str;
        default = "";
      };
      home.file = lib.mkOption {
        type = lib.types.attrsOf lib.types.anything;
        default = { };
      };
    };
  };

  realSkillsEvaluated = lib.evalModules {
    modules = [
      ../options/home-manager-modules/skills
      skillsConsumerStub
      ../home-manager-modules/skills/default.nix
      {
        # Each integration toggle lives under its own consumer namespace
        # (declared by options/home-manager-modules/skills); the dotted
        # repetition keeps the one-toggle-per-program mapping visible —
        # statix's nesting merge is cosmetic and deliberately not folded.
        programs.claude-code.enableSkillIntegration = true;
        programs.opencode.enableSkillIntegration = true;
        programs.pi-coding-agent.enableSkillIntegration = true;
        programs.pi-coding-agent.configDir = ".config/pi-agent";
      }
    ];
    specialArgs = {
      inherit pkgs;
      self = realRepoFlake;
    };
  };

  realSkillsCfg = realSkillsEvaluated.config;

  # Real source directories, statically referenced so the builder sees real
  # store copies rather than strings it would have to realise itself. This
  # map is the single roster of the corpus: adding a sixth skill is a
  # one-line edit here, never a second list to keep in sync.
  localSkillSources = {
    "container-load-profiling" = ../home-manager-modules/skills/skills/container-load-profiling;
    "deploy-handoff" = ../home-manager-modules/skills/skills/deploy-handoff;
    "nix-config-lifecycle" = ../home-manager-modules/skills/skills/nix-config-lifecycle;
    "observability-contract" = ../home-manager-modules/skills/skills/observability-contract;
    "post-deploy-validation" = ../home-manager-modules/skills/skills/post-deploy-validation;
  };

  localSkillSlugs = lib.attrNames localSkillSources;

  # container-load-profiling predates the <500-char description discipline
  # and is deliberately exempt from the length guard; the remaining guards
  # apply to all five.
  lengthCheckedSkillSlugs = lib.subtractLists [ "container-load-profiling" ] localSkillSlugs;

  deliveredClaudeSkills = realSkillsCfg.programs.claude-code.skills;
  deliveredOpencodeSkills = realSkillsCfg.programs.opencode.skills;
  deliveredPiKeys = builtins.attrNames realSkillsCfg.home.file;

  deliveredEverywhereForSlug =
    slug:
    builtins.elem slug (builtins.attrNames deliveredClaudeSkills)
    && builtins.elem slug (builtins.attrNames deliveredOpencodeSkills)
    && builtins.elem "${realSkillsCfg.programs.pi-coding-agent.configDir}/skills/${slug}" deliveredPiKeys;

  realSkillsFullyDistributed =
    lib.all deliveredEverywhereForSlug localSkillSlugs
    && lib.all (a: a.assertion) realSkillsCfg.assertions;

  # Shared canonicalisation checker used by BOTH the fixture builder and the
  # real-corpus check below — one definition removes the "fixture passes,
  # real corpus stale" divergence seed. Depends on $bundle and fail() being
  # defined by the including script before interpolation.
  checkHeadScript = ''
    check_head() { # check_head <file> <key>
      [ "$(sed -n '1p' "$bundle/$1")" = "---" ] || fail "$1: opening fence"
      [ "$(sed -n '2p' "$bundle/$1")" = "name: $2" ] || fail "$1: name line"
      [ "$(sed -n '3p' "$bundle/$1")" = "mode: all" ] || fail "$1: mode line"
      grep -q '^description:' "$bundle/$1" || fail "$1: description missing"
    }
  '';

  # Builder assertion 1 — real agent corpus: fleet-validator and nix-wizard
  # materialise with canonical front matter (membership via directory
  # listing, never a count).
  realAgentCorpusCheck =
    pkgs.runCommand "ai-agents-real-corpus-check"
      {
        bundleOut = realAiMaterialised;
        nativeBuildInputs = [
          pkgs.coreutils
          pkgs.gnused
          pkgs.gnugrep
        ];
      }
      ''
        set -euo pipefail
        bundle="$bundleOut"
        fail() { echo "FAIL: $1" >&2; exit 1; }

        # Same checker the fixtures use, shared verbatim.
        ${checkHeadScript}

        ls "$bundle" > /dev/null
        check_head fleet-validator.md fleet-validator
        check_head nix-wizard.md nix-wizard

        echo "real agent corpus distribution passed"
        cat "$bundle/fleet-validator.md" > "$out"
      '';

  # Builder assertion — local skills arrive through the opencode surface as
  # directories carrying SKILL.md (the pi/claude surfaces are checked
  # structurally above). Values interpolate to real store copies; the
  # claude/opencode assignments alias cfg.skills values 1:1, so resolving
  # here proves the delivery path for the local corpora.
  opencodeSurfaceChecks = lib.concatStringsSep "\n" (
    map (slug: ''
      [ -d '${
        deliveredOpencodeSkills.${slug}
      }' ] || fail "opencode surface: ${slug} not delivered as a directory"
      [ -f '${
        deliveredOpencodeSkills.${slug}
      }/SKILL.md' ] || fail "opencode surface: ${slug} lacks SKILL.md"
    '') localSkillSlugs
  );

  realSkillDeliverySurfaceCheck =
    pkgs.runCommand "real-skill-delivery-surface-check"
      {
        nativeBuildInputs = [ pkgs.coreutils ];
      }
      ''
        set -euo pipefail
        fail() { echo "FAIL: $1" >&2; exit 1; }

        ${opencodeSurfaceChecks}

        echo "local skill delivery surfaces passed"
        echo ok > "$out"
      '';

  # Supplementary source-hygiene guards (never a substitute for the
  # distribution assertions), read straight from the registration sources at
  # eval time. container-load-profiling predates the <500-char description
  # discipline and is exempt from the LENGTH check only; the existence,
  # name-frontmatter and description-present guards apply to all five.
  # Note: builtins.stringLength counts BYTES, so the guard is conservative
  # for multi-byte content (bytes >= characters).
  # Whitespace trim built by hand: lix's builtin set here lacks trim().
  stripSpaceLeft =
    s:
    let
      c = if builtins.stringLength s == 0 then "" else builtins.substring 0 1 s;
    in
    if c == " " || c == "\t" then
      stripSpaceLeft (builtins.substring 1 (builtins.stringLength s - 1) s)
    else
      s;

  stripSpaceRight =
    s:
    let
      n = builtins.stringLength s;
      c = if n == 0 then "" else builtins.substring (n - 1) 1 s;
    in
    if c == " " || c == "\t" then stripSpaceRight (builtins.substring 0 (n - 1) s) else s;

  trimWs = s: stripSpaceRight (stripSpaceLeft s);

  localSkillFrontmatter =
    slug:
    let
      content = builtins.readFile (localSkillSources.${slug} + "/SKILL.md");
      lines = builtins.split "\n" content;
      # Frontmatter region: strictly before the closing --- fence.
      fencePositions = builtins.genList (i: i) (builtins.length lines);
      fenceRows = builtins.filter (i: builtins.elemAt lines i == "---") fencePositions;
      # A SKILL.md missing its closing fence must fail by name, not with an
      # opaque empty-list error deep inside the parser.
      fmEnd = builtins.seq (lib.assertMsg (builtins.length fenceRows >= 2)
        "source: ${slug} SKILL.md is missing its closing '---' frontmatter fence"
      ) (builtins.elemAt fenceRows 1);
      # Lix's split interleaves empty capture placeholders between segments;
      # keep only real line strings.
      fmLines = builtins.filter (l: builtins.typeOf l == "string") (
        builtins.map (i: builtins.elemAt (builtins.tail lines) i) (builtins.genList (i: i) fmEnd)
      );
      namedLines = builtins.filter (l: builtins.substring 0 5 l == "name:") fmLines;
      descLines = builtins.filter (l: builtins.substring 0 12 l == "description:") fmLines;
    in
    {
      nameValue =
        if builtins.length namedLines == 1 then
          trimWs (
            builtins.substring 5 (builtins.stringLength (builtins.head namedLines) - 5) (
              builtins.head namedLines
            )
          )
        else
          null;
      descValue =
        if builtins.length descLines == 1 then
          trimWs (
            builtins.substring 12 (builtins.stringLength (builtins.head descLines) - 12) (
              builtins.head descLines
            )
          )
        else
          null;
    };

  localSkillHygieneIssues = builtins.filter (issue: issue != null) (
    lib.flatten (
      map (
        slug:
        let
          fm = localSkillFrontmatter slug;
        in
        [
          (
            if fm.nameValue == slug then
              null
            else
              "source: ${slug} frontmatter name is '${toString fm.nameValue}', expected '${slug}'"
          )
          (if fm.descValue == null then "source: ${slug} missing or ambiguous description" else null)
          (
            if !(builtins.elem slug lengthCheckedSkillSlugs) || fm.descValue == null then
              null
            else if builtins.stringLength fm.descValue >= 500 then
              "source: ${slug} description is ${toString (builtins.stringLength fm.descValue)} bytes (limit 499 bytes)"
            else
              null
          )
        ]
      ) localSkillSlugs
    )
  );

  skillSourceHygieneHeld = localSkillHygieneIssues == [ ];

  # Builder companion: hardcoded IPv4 literal ban over the four new skills.
  # Dot literals stay inside character classes so the grep pattern carries no
  # backslashes for the Nix indented string to mangle.
  hardcodedIpScans = lib.concatStringsSep "\n" (
    map (slug: ''
      if grep -rnEq '192[.]168[.][0-9]+[.][0-9]+' -- '${localSkillSources.${slug}}'; then
        fail "source: ${slug} contains a hardcoded IPv4 literal"
      fi
    '') lengthCheckedSkillSlugs
  );

  skillIpScanCheck =
    pkgs.runCommand "skill-source-hygiene-ip-scan"
      {
        nativeBuildInputs = [ pkgs.gnugrep ];
      }
      ''
        set -euo pipefail
        fail() { echo "FAIL: $1" >&2; exit 1; }

        ${hardcodedIpScans}

        echo "skill source IP scan passed"
        echo ok > "$out"
      '';
  # Fixture-corpus assertions kept verbatim as a named binding, composed
  # with the real-corpus guards after `in` in flat form.
  originalFixtureChecks =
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
                  ''
                    set -euo pipefail
                    bundle="$bundleOut"
                    product='${productSource}'

                    fail() { echo "FAIL: $1" >&2; exit 1; }

                    [ "$(ls "$bundle" | wc -l)" -eq 3 ] || fail "expected 3 materialised files"

                    # Shared with the real-corpus check; one definition.
                    ${checkHeadScript}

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
                  ''
              )
          )
      );

  # nix build only instantiates the RETURNED derivation; aggregate every
  # check derivation as a hard dependency so one exit status covers the
  # fixture corpus, the real-corpus bundle, the delivery surfaces and the
  # IP scan alike.
  aggregatedChecks =
    pkgs.runCommand "ai-agents-materialisation-aggregate"
      {
        corpusOut = realAgentCorpusCheck;
        surfacesOut = realSkillDeliverySurfaceCheck;
        ipScanOut = skillIpScanCheck;
        fixtureOut = originalFixtureChecks;
      }
      ''
        set -euo pipefail
        for d in "$corpusOut" "$surfacesOut" "$ipScanOut" "$fixtureOut"; do
          [ -e "$d" ] || { echo "FAIL: missing check output $d" >&2; exit 1; }
        done
        echo "all materialisation checks passed" > "$out"
      '';
in
builtins.seq
  (lib.assertMsg realAgentsFullyDistributed "real agents corpus not fully distributed (member missing or opencode xdg branch divergent)")
  (
    builtins.seq
      (lib.assertMsg realSkillsFullyDistributed "real skills corpus missed a delivery surface or tripped its assertions")
      (
        builtins.seq realAgentCorpusCheck (
          builtins.seq realSkillDeliverySurfaceCheck (
            builtins.seq (lib.assertMsg skillSourceHygieneHeld (
              "skill source hygiene guards tripped: " + lib.concatStringsSep "; " localSkillHygieneIssues
            )) (builtins.seq skillIpScanCheck aggregatedChecks)
          )
        )
      )
  )
