# Host-side attachment point for the resident MiniMax-H3 video generator.
# Mirrors modules/halogen-flash-server/default.nix: this module is a thin
# importer; declarations AND implementation live in
# options/modules/minimax-h3. Missingno attaches it (disabled by default);
# flip services.minimax-h3.enable deliberately once the licence and
# artefact-integrity gates in .tmp/h3-plan/REPORT.md (§6.4, §5.3) are
# cleared. Disabling has no effect on halogen-flash-server or llama-cpp.
{ ... }:
{
  imports = [ ../../options/modules/minimax-h3 ];

  services.minimax-h3 = {
    enable = true;
    webUi.enable = true;
  };
}
