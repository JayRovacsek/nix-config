# Wiring test for services.opencode-serve-jail: stubbed ai-jail/opencode
# packages keep it hermetic and fast (no Rust build, no bwrap/userns needed
# in the VM, no giant closures) while still exercising OUR contract: flag
# assembly and order, env-file plumbing, layout initialisation, user/group
# creation, and the absence of any firewall exposure. Real-package behaviour
# (binds, pairing, tailscale serve) is verified on-host post-deploy
# (operator runbook).
{ pkgs, self }:
pkgs.testers.runNixOSTest {
  name = "opencode-serve-jail";

  nodes.machine =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    {
      imports = [
        self.nixosModules.ai-jail
        self.nixosModules.opencode-serve-jail
        self.nixosModules.tailscale
        ../options/modules/agenix/mock.nix
      ];

      config = {
        _module.args.self = self;

        # Mock secrets for the jail password and the tailscale pre-auth key.
        age.secrets = {
          opencode-serve-password.path = pkgs.writeText "opencode-serve-password" "OPENCODE_PASSWORD=vm-test-not-real";
          tailnet-preauth.path = pkgs.writeText "tailnet-preauth" "tskey-auth-vm-test-placeholder";
        };

        programs.ai-jail = {
          enable = true;
          package = pkgs.writeShellScriptBin "ai-jail" ''
            printf '%s\n' "$*" >> /tmp/ai-jail-invocation
            exec sleep 100000
          '';
        };

        services.opencode-serve-jail = {
          enable = true;
          opencodePackage = pkgs.writeShellScriptBin "opencode" "sleep 100000";
          passwordFile = config.age.secrets.opencode-serve-password.path;
          # tailscaled cannot register with a controller inside the VM test;
          # the serve front itself is verified on-host.
          tailscaleServe.enable = false;
        };

        # modules/tailscale flips global DNS to 100.100.100.100 and would
        # start tailscaled against a placeholder key; neither is wanted here.
        # (Importing it anyway is deliberate: it empirically exercises that
        # the module's side effects are containable.)
        networking.nameservers = lib.mkForce [ "1.1.1.1" ];
        networking.firewall.enable = false;
        systemd.services.tailscaled.wantedBy = lib.mkForce [ ];
      };
    };

  testScript = ''
    machine.wait_for_unit("opencode-serve-jail.service")
    # TCG-era boots are slow; wait for the stub to record its invocation
    # rather than sleeping blindly.
    machine.wait_for_file("/tmp/ai-jail-invocation", 120)

    invocation = machine.succeed("cat /tmp/ai-jail-invocation")
    assert "--network" in invocation, invocation
    assert "--env-from-file" in invocation, invocation
    assert invocation.rstrip().endswith(
        "opencode serve --service --hostname 127.0.0.1 --port 4096"
    ), invocation
    # Steady-state liveness after startup.
    machine.succeed("systemctl is-active --quiet opencode-serve-jail.service")

    # Layout initialisation ran as the service user.
    machine.succeed(
        "grep -q halogen-server /var/lib/opencode-serve/.config/opencode/opencode.jsonc"
    )
    # The yolo-parity deny list ships in the generated config.
    machine.succeed("grep -q deny /var/lib/opencode-serve/.config/opencode/opencode.jsonc")
    machine.succeed("grep -q 'rm -rf' /var/lib/opencode-serve/.config/opencode/opencode.jsonc")
    machine.succeed("test -d /var/lib/opencode-serve/workspace")
    machine.succeed("getent passwd opencode-serve")

    # The port is never bound outside the (stubbed) jail process, and no
    # firewall rule exists for it: ingress is tailnet-only by construction.
    # Positive control first: a fail-based negative assertion would falsely
    # pass if the tool itself were absent (command-not-found is non-zero
    # too), so prove ss exists before trusting its silence about port 4096.
    machine.succeed("command -v ss")
    machine.fail("ss -ltn | grep -q ':4096 '")
  '';
}
