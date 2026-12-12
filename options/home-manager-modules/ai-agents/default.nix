{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (lib)
    attrNames
    concatStringsSep
    escapeShellArg
    filterAttrs
    literalExpression
    mapAttrsToList
    mkEnableOption
    mkIf
    mkOption
    types
    ;

  cfg = config.programs.ai-agents;
  inherit (config.programs) claude-code opencode;

  mkIntegrationOption =
    name:
    mkOption {
      type = types.bool;
      default = false;
      description = ''
        Whether to distribute the agents from {option}`programs.ai-agents.agents`
        to {option}`programs.${name}`.

        Note: distributed agents coexist with any agents declared directly
        under {option}`programs.${name}.agents`; colliding names follow
        standard Home Manager merge behaviour.
      '';
    };

  # Agent keys become file names, derivation steps and front matter values,
  # so restrict them to characters that are unambiguous in all three places.
  # Offenders fail evaluation immediately rather than being mangled mid-build.
  invalidKeys = filterAttrs (key: _: (builtins.match "[a-z0-9][a-z0-9._-]*" key) == null) cfg.agents;

  # Classify each manifest value without import-from-derivation: a real Nix
  # path (such as ./agents/nix-wizard.md) or a string rooted at /nix/store
  # (such as "${pkg}/share/agents/x.md") denotes an existing file, while any
  # other string is inline agent content. Store path strings built by
  # interpolating package derivations carry Nix dependency context
  # automatically, so the hosted artefacts are always present at build time.

  injectAgent = pkgs.writeText "inject-agent-frontmatter.py" ''
    #!/usr/bin/env python3
    """Normalise an agent file's YAML front matter for dual-target delivery.

    Rebuilds the front matter deterministically so that exactly one `name:`
    (matching the manifest key) and one `mode: all` are present, provider
    specific `model:` pins are dropped, and it fails loudly when no
    non-empty `description:` exists. The body after the closing fence is
    reproduced verbatim as UTF-8 text (CRLF line endings are normalised to
    LF). Applying this to its own output is a no-op.
    Lines belonging to multi-line front matter values, such as block scalar
    descriptions, are interior bytes and are never disturbed.
    """

    import sys

    NEWLINE = chr(10)

    key, source, destination = sys.argv[1], sys.argv[2], sys.argv[3]

    with open(source, encoding="utf-8") as handle:
        raw = handle.read()

    lines = raw.split(NEWLINE)
    if lines[0] != "---":
        sys.exit(f"{source}: missing opening '---' fence")
    if "---" not in lines[1:]:
        sys.exit(f"{source}: missing closing '---' fence")
    close = lines.index("---", 1)

    front_matter = [
        line
        for line in lines[1:close]
        if not line.startswith(("name:", "mode:", "model:"))
    ]
    if not any(
        line.startswith("description:") and line.split(":", 1)[1].strip()
        for line in front_matter
    ):
        sys.exit(f"{source}: missing or empty 'description:' in front matter")

    out = ["---", "name: " + key, "mode: all", *front_matter]
    out.extend(lines[close:])

    with open(destination, "w", encoding="utf-8") as handle:
        handle.write(NEWLINE.join(out))
  '';

  # Materialise every curated agent once, into a directory of <key>.md files
  # with canonical front matter. Values are resolved to store files at
  # evaluation time: real paths are copied in automatically, /nix/store
  # strings are shell-quoted for argv safety, and inline content is wrapped
  # in a store file, so every branch converges on the same inject step. Both
  # integrations then deliver from these real store paths: Home Manager
  # symlinks files when handed actual paths, whereas bare strings would be
  # written out as inline content.
  materialiseSteps = mapAttrsToList (
    key: value:
    let
      source =
        if builtins.typeOf value == "path" then
          value
        else if lib.hasPrefix "/nix/store/" value then
          escapeShellArg value
        else
          pkgs.writeText "ai-agent-${key}-source" (toString value);
    in
    ''
      python3 ${injectAgent} ${escapeShellArg key} ${source} "$out/${key}.md"
    ''
  ) cfg.agents;

  materialisedAgents =
    pkgs.runCommand "ai-agents-materialised"
      {
        nativeBuildInputs = [ pkgs.python3 ];
      }
      (
        ''
          set -euo pipefail
          mkdir -p "$out"
        ''
        + concatStringsSep "\n" materialiseSteps
      );

in
{
  options.programs = {
    ai-agents = {
      enable = mkEnableOption "shared AI agents";

      agents = mkOption {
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
            code-reviewer = ./agents/code-reviewer.md;
            packaged-agent = "\''${pkgs.my-agents}/share/agents/packaged.md";
            inline-agent = '''
              ---
              description: An inline agent
              ---
              Do the thing.
            ''';
          }
        '';
        description = ''
          Agents shared between coding assistants, keyed by agent name
          (without the `.md` suffix). Keys must consist of lowercase
          letters, digits and the characters `.`, `_` and `-`.

          Each value is either inline content or a path to a file, including
          Nix store paths such as an agent file from a package. Form store
          path strings by interpolating a derivation so the materialisation
          build registers the dependency; a pasted literal /nix/store path
          would carry none.
        '';
      };

      # Internal hook for tests and inspection, following the same pattern as
      # upstream's programs.claude-code.finalPackage.
      materialisedPackage = mkOption {
        type = types.nullOr types.package;
        default = null;
        internal = true;
        description = ''
          Derivation materialising every configured agent with canonical
          front matter, or null when {option}`enable` is false.
        '';
      };
    };

    claude-code.enableAgentIntegration = mkIntegrationOption "claude-code";

    opencode.enableAgentIntegration = mkIntegrationOption "opencode";
  };

  config = mkIf cfg.enable {
    programs.ai-agents.materialisedPackage = materialisedAgents;

    assertions = [
      {
        assertion = invalidKeys == { };
        message =
          "programs.ai-agents.agents keys must be lowercase alphanumeric with ._- separators; offending: "
          + concatStringsSep ", " (attrNames invalidKeys);
      }
    ];

    programs.claude-code.agentsDir = mkIf claude-code.enableAgentIntegration materialisedAgents;

    # Sources point into the materialised derivation; interpolating the
    # derivation handle into each source string registers the dependency
    # edge that guarantees the bundle exists before activation links it.
    xdg.configFile = mkIf opencode.enableAgentIntegration (
      lib.mapAttrs' (
        name: _:
        lib.nameValuePair "opencode/agents/${name}.md" {
          source = "${materialisedAgents}/${name}.md";
        }
      ) cfg.agents
    );
  };
}
