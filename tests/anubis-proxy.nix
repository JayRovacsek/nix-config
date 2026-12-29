# Smoke test: the Anubis instance engine proxies through to a mock target.
#
# Reinstated from the suite removed in 6c6435d1, adapted to the
# inventory-driven module (the generated production instances come from
# common/config.nix; this hermetic node forces its own single-instance map
# instead, proving the underlying engine independent of the fleet roster).
{ pkgs, self }:
pkgs.testers.runNixOSTest {
  name = "anubis-proxy";

  nodes.machine =
    { lib, pkgs, ... }:
    {
      imports = [ self.nixosModules.anubis ];

      _module.args.self = self;

      # mkForce replaces the inventory-generated map wholesale, keeping the
      # test hermetic against future roster changes.
      services.anubis.instances = lib.mkForce {
        default = {
          enable = true;
          settings = {
            BIND = lib.mkForce ":4444";
            TARGET = lib.mkForce "http://127.0.0.1:9000";
          };
        };
      };

      systemd.services.mock-target = {
        description = "Mock Target Service";
        wantedBy = [ "multi-user.target" ];
        serviceConfig.ExecStart = "${pkgs.python3}/bin/python3 -m http.server 9000";
      };

      networking.firewall.allowedTCPPorts = [
        4444
        9000
      ];
    };

  testScript = ''
    machine.wait_for_unit("mock-target.service")
    machine.wait_for_open_port(9000)

    machine.wait_for_unit("anubis-default.service")
    machine.wait_for_open_port(4444)

    # Private peers pass through untouched: Anubis proxies to the mock target.
    machine.succeed("curl -v -H 'X-Real-IP: 127.0.0.1' http://127.0.0.1:4444 | grep 'Directory listing'")
  '';
}
