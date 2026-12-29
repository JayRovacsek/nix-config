{
  pkgs,
  coreutils,
  findutils,
  fetchFromGitHub,
  ...
}:
pkgs.stdenv.mkDerivation {
  name = "minimax-h3-skills";

  # Prompt skills bundled with the MiniMax H3 video generator
  # (README: https://github.com/MiniMax-AI/MiniMax-H3 — "MiniMax H3
  # Skills": one prompt-writing skill plus eight style-specific video
  # generation skills).
  #
  # Vetted 2026-12-28 at the pinned revision below (extension-vetting
  # workflow): every SKILL.md read end-to-end — pure prompt guidance
  # with confirmation gates, no code execution, no credential or
  # exfiltration directives, no hostile network targets. Residual
  # operator caveats:
  #   1. Licence void: the repository carries NO licence file; its
  #      README points at the MiniMax H3 Community Licence for the
  #      model weights, and the skills content has no self-contained
  #      grant. Retrieved-text review lives with the services.
  #      minimax-h3 module gates (.tmp/h3-plan/REPORT.md).
  #   2. Portability: eight skills declare a "Requires the MiniMax
  #      Hub agent … not portable" compatibility line (they orchestrate
  #      hub_generate_* tooling). Off-Hub they degrade to inert prompt
  #      frameworks; only h3-prompt-writing is fully standalone.
  src = fetchFromGitHub {
    owner = "MiniMax-AI";
    repo = "MiniMax-H3";
    rev = "199b7d0e1fd95e7b3eafa8c15eca692534142427";
    hash = "sha256-5NntsRyQoFEjwLkSeywSESV7kwwkoHW3QO1ULwXX4dc=";
  };

  installPhase = ''
    ${coreutils}/bin/mkdir -p "$out/share/skills"

    for dir in "$src"/skills/*/; do
      [ -d "$dir" ] || continue
      name="$(basename "$dir")"
      echo "Installing $dir -> $out/share/skills/$name"
      ${coreutils}/bin/cp -r "$dir" "$out/share/skills/"
    done

    # Operator instruction (2026-12-28): the packaged copies ship the
    # English skill definitions only; the bilingual companion files
    # SKILL.cn.md are stripped rather than exposed through the agent
    # integration (which keys skills by directory, duplicates included).
    # Copies inherit read-only store modes, so normalise writability
    # before deleting in place.
    ${coreutils}/bin/chmod -R u+w "$out/share/skills"
    ${findutils}/bin/find "$out/share/skills" -name 'SKILL.cn.md' -delete
  '';
}
