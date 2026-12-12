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
        { pkgs, ... }:
        {
          imports = [ ../options/modules/bedrock-connect ];

          _module.args.self = self;

          networking.hostName = "blocked";

          services.bedrock-connect = bcService // {
            openFirewall = false;
          };

          environment.systemPackages = [ pkgs.iproute2 ];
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
      # The tester links nodes over a shared 192.168.1.0/24 segment; the
      # 10.0.2.x leases are per-VM NAT and NOT routable between machines.
      # Select the shared-segment address explicitly (fail loudly rather
      # than probe a black hole if the harness layout ever changes).
      def pick_shared_addr(machine):
          out = machine.succeed(
              "ip -4 -o addr show scope global"
              + " | grep -F '192.168.1.'"
              + " | awk '{print $4}' | cut -d/ -f1 | head -n1"
          ).strip()
          assert out, "no 192.168.1.x address found on %s" % machine
          return out

      server_addr = pick_shared_addr(server)

      # The HTTP signalling listener answers from another machine (the
      # probe counts any HTTP response class as accepted; transport
      # silence fails).
      client.wait_until_succeeds(
          f"python3 ${probe} http {server_addr} 19134",
          timeout=dt.timedelta(seconds=180),
      )

      # --- transport override: raknet UDP bind --------------------------
      raknet.wait_for_unit("bedrock-connect-server.service")
      # The unit is Type=simple, so "active" only means the JVM exec'd;
      # poll the kernel socket table instead of racing startup. Check both
      # address families: the JVM may bind a dual-stack IPv6 wildcard,
      # which only ever shows in /proc/net/udp6. 4ABE is 19134.
      raknet.wait_until_succeeds(
          "cat /proc/net/udp /proc/net/udp6 2>/dev/null | grep -q ':4ABE '",
          timeout=dt.timedelta(seconds=120),
      )

      # --- surface minimality (kernel-side, firewall-free) --------------
      # Cross-node "closed port" probes are meaningless under the NixOS
      # firewall (unauthorised traffic drops silently, even on closed
      # ports), so inspect the listener inventory directly: every java
      # socket, TCP and UDP alike, must sit on the configured port (the
      # UDP count may legitimately be zero in nethernet mode). The
      # "|| true" guards keep zero-match greps from poisoning the
      # errexit-prone pipeline.
      server.succeed(
          "at=$(ss -ltnpH | grep -c java || true); "
          + "bt=$(ss -ltnpH 'sport = :19134' | grep -c java || true); "
          + "au=$(ss -lunpH | grep -c java || true); "
          + "bu=$(ss -lunpH 'sport = :19134' | grep -c java || true); "
          + "test \"$at\" = \"$bt\" && test \"$au\" = \"$bu\" && test \"$bt\" -ge 1"
      )

      # Timers and the stdin reader must not destabilise the unit after
      # the probing above.
      server.succeed("systemctl is-active bedrock-connect-server")
      server.succeed('test "$(systemctl show -p NRestarts --value bedrock-connect-server)" = 0')

      # --- negative control: openFirewall=false really gates -----------
      blocked.wait_for_unit("bedrock-connect-server.service")
      blocked_addr = pick_shared_addr(blocked)
      # Same transport, no rules: the probe must observe a silent drop
      # (timeout), proving inbound reachability stems from module-managed
      # firewall state and not ambient allowance.
      client.wait_until_succeeds(
          f"python3 ${probe} filtered {blocked_addr} 19134",
          timeout=dt.timedelta(seconds=60),
      )
    '';
}
