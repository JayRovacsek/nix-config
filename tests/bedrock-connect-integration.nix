{ pkgs, self }:
pkgs.testers.runNixOSTest {
  name = "bedrock-connect-integration";

  nodes =
    let
      # Each service node imports the options module directly rather than
      # the flake's nixosModules.bedrock-connect entry: that wrapper pulls
      # in the site glue (modules/bedrock-connect), which would merge its
      # own Home Server entry and inventory-driven port into every node
      # and muddy the unit under test. Self injection still feeds the
      # package default (self.packages.…bedrock-connect).
      #
      # Shared service configuration for the bedrock-connect bearing
      # nodes; a deliberate non-default port exercises the environment
      # propagation (BC_PORT/BC_WEBRTC_PORT) rather than the module
      # default binding path.
      bcService = {
        enable = true;
        port = 19134;
        servers = [
          {
            name = "Integration Server";
            iconUrl = "https://integration.invalid/icon.png";
            address = "127.0.0.1";
            port = 25565;
          }
        ];
      };
    in
    {
      # Default transport (nethernet): HTTP signalling listens on TCP and
      # is exercised cross-node. The NetherNet ICE UDP side binds only
      # opportunistically inside lab/hermetic networks, so acceptance is
      # demonstrated on the TCP plane; UDP-plane validation rides on the
      # raknet node below, whose listener binds synchronously.
      server =
        { pkgs, ... }:
        {
          imports = [ ../options/modules/bedrock-connect ];

          _module.args.self = self;

          networking.hostName = "server";

          services.bedrock-connect = bcService;

          environment.systemPackages = [ pkgs.iproute2 ];
        };

      # Transport override coverage: net_mode "raknet" swaps the stack to
      # a plain RakNet UDP listener on the configured port, proving the
      # environment overlay honours user tweaks without stripping the
      # module-managed baseline.
      raknet =
        { pkgs, ... }:
        {
          imports = [ ../options/modules/bedrock-connect ];

          _module.args.self = self;

          networking.hostName = "raknet";

          services.bedrock-connect = bcService // {
            environment.BC_NET_MODE = "raknet";
          };

          environment.systemPackages = [ pkgs.gnugrep ];
        };

      # Negative control for the firewall story: the service runs the
      # identical stack, but openFirewall=false removes every inbound
      # rule the module contributes, so nothing may reach it cross-node.
      blocked =
        { ... }:
        {
          imports = [ ../options/modules/bedrock-connect ];

          _module.args.self = self;

          networking.hostName = "blocked";

          services.bedrock-connect = bcService // {
            openFirewall = false;
          };
        };

      client =
        { pkgs, ... }:
        {
          networking.hostName = "client";

          environment.systemPackages = [ pkgs.python3 ];

          environment.etc."bedrock-connect-probe".text = builtins.readFile ./bedrock-connect-probe.py;
        };
    };

  testScript =
    let
      probe = "/etc/bedrock-connect-probe";
    in
    ''
      import datetime as dt

      start_all()

      # --- service lifetime (nethernet default transport) -------------
      server.wait_for_unit("bedrock-connect-server.service")

      # Human-facing forensics on the serial stream: unit state plus the
      # recent journal, dumped before any assertion can trip. Boot-time
      # journal lines are deliberately NOT asserted on: the tester's RTC
      # step during boot rotates the volatile journal away, so content
      # assertions there are racy by construction. Health is proven
      # mechanically below instead.
      server.succeed("systemctl status -l --no-pager bedrock-connect-server.service > /dev/console 2>&1 || true")
      server.succeed("journalctl -u bedrock-connect-server --no-pager -n 60 > /dev/console 2>&1 || true")

      # Deterministic bind proof: the TCP signalling socket answers on
      # localhost once the JVM is up.
      server.wait_for_open_port(19134, timeout=dt.timedelta(seconds=300))

      # The unit environment carries the module-managed baseline: the
      # webrtc port must track the configured port exactly.
      server.succeed(
          'systemctl show -p Environment --value bedrock-connect-server | grep -q "WEBRTC_PORT=19134"'
      )
      server.succeed(
          'systemctl show -p Environment --value bedrock-connect-server | grep -qE "(^| )BC_PORT=19134"'
      )

      # NetherNet state persists under dataDir, owned by the service user.
      server.wait_until_succeeds(
          "test -s /var/lib/bedrock-connect/nethernet/identity.pem",
          timeout=dt.timedelta(seconds=120),
      )
      server.succeed(
          'test "$(stat -c %U /var/lib/bedrock-connect/nethernet/identity.pem)" = bedrock-connect'
      )

      # --- acceptance: cross-node TCP ----------------------------------
      server_addr = server.succeed("hostname -I").split()[0]

      # The HTTP signalling listener answers from another machine (the
      # probe counts any HTTP response class as accepted; transport
      # silence fails).
      client.wait_until_succeeds(
          f"python3 ${probe} http {server_addr} 19134",
          timeout=dt.timedelta(seconds=180),
      )

      # --- transport override: raknet UDP bind --------------------------
      raknet.wait_for_unit("bedrock-connect-server.service")
      # RakNet binds synchronously before the banner, so by now the UDP
      # socket for the configured port must exist kernel-side. Check both
      # families: the JVM may bind a dual-stack IPv6 wildcard, which only
      # ever shows in /proc/net/udp6.
      raknet.succeed("cat /proc/net/udp /proc/net/udp6 2>/dev/null | grep -q ':4ABE '")

      # --- surface minimality (kernel-side, firewall-free) --------------
      # Cross-node "closed port" probes are meaningless under the NixOS
      # firewall (unauthorised traffic drops silently, even on closed
      # ports), so inspect the listener inventory directly: every java
      # listener must sit on the configured port and no others.
      server.succeed(
          "a=$(ss -ltnpH | grep -c java); "
          + "b=$(ss -ltnpH 'sport = :19134' | grep -c java); "
          + "test \"$a\" = \"$b\" && test \"$b\" -ge 1"
      )

      # Timers and the stdin reader must not destabilise the unit after
      # the probing above.
      server.succeed("systemctl is-active bedrock-connect-server")
      server.succeed('test "$(systemctl show -p NRestarts --value bedrock-connect-server)" = 0')

      # --- negative control: openFirewall=false really gates -----------
      blocked.wait_for_unit("bedrock-connect-server.service")
      blocked_addr = blocked.succeed("hostname -I").split()[0]
      # Same transport, no rules: the probe must observe a silent drop
      # (timeout), proving inbound reachability stems from module-managed
      # firewall state and not ambient allowance.
      client.wait_until_succeeds(
          f"python3 ${probe} filtered {blocked_addr} 19134",
          timeout=dt.timedelta(seconds=60),
      )
    '';
}
