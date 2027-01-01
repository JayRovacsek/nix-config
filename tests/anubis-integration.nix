# Integration test: Nginx -> Anubis -> backend, the production nesting
# topology (nidorina fronting natu-fronted services).
#
# Reinstated from the suite removed in 6c6435d1 and strengthened: the
# original asserted only transparent pass-through for private peers; this
# adds a negative case proving classifier-tagged scrapers actually receive
# the challenge interstitial instead of content. Challenge copy drifts
# between Anubis releases, so the negative assertion deliberately tests
# absence-of-backend-content plus a lenient marker alternation — tune the
# alternation if an upgrade changes the served template.
{ pkgs, self }:
pkgs.testers.runNixOSTest {
  name = "anubis-integration";

  nodes = {
    backend =
      { pkgs, ... }:
      {
        networking.firewall.allowedTCPPorts = [ 3000 ];
        systemd.services.mock-app = {
          description = "Mock Protected Application";
          wantedBy = [ "multi-user.target" ];
          serviceConfig.ExecStart = "${pkgs.python3}/bin/python3 -m http.server 3000 --directory ${pkgs.writeTextDir "index.html" "Protected content served behind Anubis"}";
        };
      };

    proxy =
      { lib, ... }:
      {
        imports = [ self.nixosModules.anubis ];

        _module.args.self = self;

        # Hermetic instance map (mkForce replaces the inventory-generated
        # fleet) pointed at the backend node. Bind networks are pinned to tcp
        # explicitly: the current nixpkgs pin defaults them to unix sockets,
        # which would classify ":4444" as a socket path and trip the
        # module's runtime-directory-prefix assertion.
        services.anubis.instances = lib.mkForce {
          default = {
            enable = true;
            settings = {
              BIND = lib.mkForce ":4444";
              BIND_NETWORK = lib.mkForce "tcp";
              METRICS_BIND = lib.mkForce ":4445";
              METRICS_BIND_NETWORK = lib.mkForce "tcp";
              TARGET = lib.mkForce "http://backend:3000";
            };
          };
        };

        # Minimal Nginx mirroring the Nidorina setup (Nginx -> Anubis),
        # including the forwarded headers Anubis needs to weigh requests.
        services.nginx = {
          enable = true;
          virtualHosts."hydra.test" = {
            locations."/" = {
              proxyPass = "http://127.0.0.1:4444";
              extraConfig = ''
                proxy_set_header Host $host;
                proxy_set_header X-Real-IP $remote_addr;
                proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
                proxy_set_header X-Forwarded-Proto $scheme;
              '';
            };
          };
        };

        networking.firewall.allowedTCPPorts = [
          80
          4444
        ];
      };
  };

  testScript = ''
    start_all()

    backend.wait_for_unit("mock-app.service")
    backend.wait_for_open_port(3000)

    proxy.wait_for_unit("anubis-default.service")
    proxy.wait_for_unit("nginx.service")
    proxy.wait_for_open_port(4444)
    proxy.wait_for_open_port(80)

    # Positive case 1: direct access to Anubis from a private peer passes
    # through (historical parity — internal traffic is not challenged).
    proxy.succeed("curl -sf -H 'X-Real-IP: 127.0.0.1' http://127.0.0.1:4444/ | grep 'Protected content'")

    # Positive case 2: same, via the Nginx front (header fidelity).
    proxy.succeed("curl -sf -H 'Host: hydra.test' http://127.0.0.1:80/ | grep 'Protected content'")

    # Negative case: scraper-classified agents must receive the challenge
    # interstitial rather than backend content. Both legs fail loudly — if
    # nothing answers at all, the marker grep cannot match and the test goes
    # red. The alternation acknowledges that challenge copy drifts between
    # Anubis releases — refresh it deliberately on template changes rather
    # than neutering the check.
    proxy.succeed(
      "sh -c \"body=$(curl -sL -A 'Mozilla/5.0 (compatible; GPTBot/Crawler-ScraperTest)' http://127.0.0.1:80/); "
      "if echo \"$body\" | grep -qi 'Protected content'; then exit 1; fi\""
    )
    proxy.succeed(
      "sh -c \"body=$(curl -sL -A 'scrapertester' http://127.0.0.1:80/); "
      "echo \"$body\" | grep -Eqi 'making a widget|proof.of.work|challenge'\""
    )
  '';
}
