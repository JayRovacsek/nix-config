{
  lib,
  pkgs,
  self,
  ...
}:
let
  inherit (self.packages.${pkgs.stdenv.hostPlatform.system}) rea;

  # Align the fastmcp family against mcp 1.x, mirroring the pin upstream
  # mcp-nixos applies internally via overrideScope. Against mcp >= 2,
  # fastmcp-slim both flags itself broken (meta.broken =
  # versionAtLeast mcp.version "2") and imports `McpError`, which the mcp
  # 2 API renamed to `MCPError` — the latter crashing installCheckPhase
  # with an ImportError. Pinning the scope dissolves both issues
  # organically, needing no metadata falsification.
  scoped = pkgs.python3Packages.overrideScope (
    final: _prev: {
      mcp = final.mcp_1;
    }
  );

  # fastmcp 3.4.7 ships an OAuth storage snapshot expectation that drifted
  # from what its own proxy serialises (an extra `issuer: None` field), so
  # fastmcp's checkPhase fails the build. The home-manager layer evaluates
  # pkgs from a bare nixpkgs import that never sees the repo overlays, so
  # the repair lives here at the consumption site. Patch retained in
  # overlays/patches/fastmcp/ so upstream checks stay enforced.
  fastmcp = scoped.fastmcp.overridePythonAttrs (old: {
    patches = (old.patches or [ ]) ++ [
      ../../overlays/patches/fastmcp/0001-oauth-proxy-storage-issuer.patch
    ];
  });

  # Swap the direct fastmcp dependency for the patched, scope-aligned
  # build. Modern pypa-hook packages declare runtime deps under
  # `dependencies` (not the legacy propagatedBuildInputs); accessed bare
  # so a future upstream rename fails loudly instead of silently reverting
  # to the broken build. Guarded on pname + version so unrelated deps are
  # untouched.
  mcp-nixos = pkgs.mcp-nixos.overridePythonAttrs (old: {
    dependencies = map (
      dep:
      if (dep.pname or null) == "fastmcp" && (dep.version or null) == fastmcp.version then
        fastmcp
      else
        dep
    ) old.dependencies;
  });
in
{
  programs.mcp = {
    enable = true;

    servers = {
      # NixOS/Home Manager/nix-darwin package & option search
      nixos.command = "${mcp-nixos}/bin/mcp-nixos";

      # Grafana: dashboards, datasources, Prometheus/Loki queries, alerting.
      # https://github.com/grafana/mcp-grafana
      # Requires GRAFANA_URL and GRAFANA_SERVICE_ACCOUNT_TOKEN in the
      # environment at runtime.
      grafana.command = "${pkgs.mcp-grafana}/bin/mcp-grafana";

      # Up-to-date library documentation from context7.com.
      # https://github.com/upstash/context7
      # Optional CONTEXT7_API_KEY in the environment for higher rate limits.
      context7.command = "${pkgs.context7-mcp}/bin/context7-mcp";

      # Firefox DevTools automation via WebDriver BiDi: page navigation, DOM
      # snapshots, console and network inspection.
      # https://github.com/mozilla/firefox-devtools-mcp
      # Auto-detects a `firefox` binary on PATH at runtime (provided by the
      # desktop home package set).
      firefox-devtools.command = "${pkgs.firefox-devtools-mcp}/bin/firefox-devtools-mcp";
    }
    # REA — Reverse Engineer Anything: MCP server for reverse engineering
    # native binaries, managed assemblies, JavaScript/Electron apps and
    # more. https://github.com/morluto/rea (packaged in packages/other/rea,
    # which only supports x86_64-linux)
    // lib.optionalAttrs (lib.meta.availableOn pkgs.stdenv.hostPlatform rea) {
      rea = {
        command = "${rea}/bin/rea";
        args = [ "mcp" ];
      };
    };
  };
}
