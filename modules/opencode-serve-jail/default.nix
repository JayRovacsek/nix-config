# Implementation of services.opencode-serve-jail (declarations in
# ../../options/modules/opencode-serve-jail). Runs `opencode serve` inside an
# ai-jail --network sandbox as a dedicated system user, bound to host
# loopback; a tailscale serve oneshot fronts it to the tailnet with managed
# HTTPS at the domain root (never funnel, never public). Enabling implies
# programs.ai-jail.enable and — when tailscaleServe is enabled — the
# tailscale client; both are asserted below.
#
# No systemd hardening stanza, deliberately: containment is ai-jail's job
# (nesting bubblewrap/Landlock/seccomp under ProtectSystem-/
# SystemCallFilter-style confinement is untested here), the blast radius is
# workspaceDir, and the perimeter is the tailnet ACL plus the opencode
# password.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.opencode-serve-jail;

  inherit (lib)
    concatMapStringsSep
    concatStringsSep
    getExe
    makeBinPath
    ;

  groupName = "opencode-serve";
  userName = groupName;

  workspaceDir = if cfg.workspaceDir == null then "${cfg.dataDir}/workspace" else cfg.workspaceDir;

  # Curated mirror of the deny subset of home-manager-modules/agent-permissions
  # (translated to the V2 `permissions` shape: action "shell", last-match-wins).
  # OpenCode's base policy allows everything unmatched, so deny rules alone
  # reproduce the yolo posture — "permissions that are not explicitly denied
  # are auto-approved"; anything denied surfaces to the mobile client instead
  # of the shell, and V2 deny rules additionally make unanalysable commands
  # fail safe. Do not hand-edit one consumer without the other — converging
  # both onto a single lib/ rules source is a tracked follow-up.
  denyPatterns = [
    "rm -rf*"
    "chmod -R 777*"
    "chmod 777*"
    "dd *"
    "mkfs*"
    "shutdown*"
    "reboot*"
    "halt*"
    "poweroff*"
    "init *"
    "kill -9*"
    "killall*"
    "pkill*"
    ":(){*"
    "curl*|*sh"
    "wget*|*sh"
    "sudo*"
    "su *"
    "doas*"
    "find*delete*"
    "find*-delete*"
    "find*-exec*rm*"
    "find*-execdir*rm*"
    "find*-ok*rm*"
    "find*-exec*unlink*"
    "find*-execdir*unlink*"
    "git push --force*"
    "git push -f*"
    "git clean -fd*"
    "git reset --hard*"
    "git commit*--no-verify*"
    "git merge*--no-verify*"
    "git cherry-pick*--no-verify*"
    "git am*--no-verify*"
    "git rebase*--no-verify*"
    "git send-email*--no-verify*"
    "git commit* -n*"
    "git commit*--no-gpg-sign*"
    "npx*"
    "bunx*"
    "pnpx*"
    "pnpm dlx*"
    "yarn dlx*"
    "npm install*"
    "npm i *"
    "npm ci*"
    "yarn install*"
    "yarn add*"
    "pnpm install*"
    "pnpm add*"
    "volta install*"
    "corepack enable*"
    "corepack prepare*"
    "uvx*"
    "pipx run*"
    "pipx install*"
    "pip install*"
    "pip3 install*"
    "uv pip install*"
    "uv tool run*"
    "uv tool install*"
    "poetry *"
    "pdm *"
    "conda *"
    "micromamba *"
    "cargo install*"
    "cargo binstall*"
    "cargo-binstall*"
    "go install*"
    "go run *://*"
    "deno run http*"
    "deno install*"
    "deno add*"
    "gem install*"
    "bundle install*"
    "composer *"
    "nix-env -i*"
    "nix-env --install*"
    "brew install*"
    "brew upgrade*"
    "port install*"
    "apt install*"
    "apt-get install*"
    "yum install*"
    "zypper install*"
    "pacman -S*"
    "apk add*"
    "snap install*"
    "flatpak install*"
    "docker run*"
    "docker pull*"
    "podman run*"
    "podman pull*"
  ];

  denyRules = map (resource: {
    inherit resource;
    action = "shell";
    effect = "deny";
  }) denyPatterns;

  # Mirrors the halogen-server provider block in
  # home-manager-modules/opencode/default.nix (source of truth for the model
  # limits: HALOGEN_CTX=524288 on services.halogen-flash-server). Kept in
  # sync manually until the provider/permission translation is factored into
  # lib/ — tracked follow-up, not this change's scope.
  opencodeConfig = pkgs.writeText "opencode.jsonc" (
    builtins.toJSON {
      "$schema" = "https://opencode.ai/config.json";
      permissions = denyRules;
      provider."halogen-server" = {
        npm = "@ai-sdk/openai-compatible";
        name = "halogen-server";
        options.baseURL = cfg.inferenceBaseUrl;
        models.${cfg.inferenceModelId} = {
          name = cfg.inferenceModelId;
          limit = {
            context = 524288;
            output = 65536;
          };
          modalities = {
            input = [
              "text"
              "image"
            ];
            output = [ "text" ];
          };
        };
      };
    }
  );

  # ai-jail flags, then the harness command and its args. The harness stays
  # the bare word `opencode` (resolved via the PATH exported below) so
  # ai-jail's known-harness state sharing keys off the command name, per the
  # upstream FAQ. Note: opencode 2.4.4 rejects `--auto` under `serve` in
  # either position; yolo parity rides in the generated config's
  # deny-listed default-allow permission base instead.
  jailArgs = [
    "--network"
    "--env-from-file"
    (toString cfg.passwordFile)
  ]
  ++ cfg.extraAiJailArgs;

  openCodeArgs = [
    "opencode"
    "serve"
    "--service"
    "--hostname"
    cfg.hostnameBind
    "--port"
    (toString cfg.port)
  ]
  ++ cfg.extraOpenCodeArgs;

  runServer = pkgs.writeShellScript "opencode-serve-jail-run" (
    concatStringsSep "\n" [
      "set -euo pipefail"
      "export PATH=${
        makeBinPath [
          cfg.aiJailPackage
          cfg.opencodePackage
          pkgs.bubblewrap
          pkgs.coreutils
        ]
      }:/run/wrappers/bin"
      "exec ${getExe cfg.aiJailPackage} ${
        concatMapStringsSep " " lib.escapeShellArg (jailArgs ++ openCodeArgs)
      }"
    ]
  );

  # Ordering companion for the daemon unit (full rationale at the
  # initialiseLayout comment below; paired with the daemon unit's
  # after=/wants= pair). Named to match the existing
  # opencode-serve-jail-tailscale-serve convention. Pulled in SOLELY by the
  # daemon unit — no wantedBy of its own, so multi-user.target still enters
  # through exactly one door — and settles inactive once successful. If this
  # ever fails on a virgin volume the daemon reverts to the legacy loud
  # 200/CHDIR crash-loop (never a silent pass): that is precisely the regime
  # this pairing exists to retire.
  layoutUnit = "opencode-serve-jail-layout";

  createLayoutDirs = pkgs.writeShellScript "opencode-serve-jail-layout-dirs" ''
    set -euo pipefail
    install -d -m 0750 -o ${userName} -g ${groupName} \
      "${cfg.dataDir}/.config/opencode" \
      "${workspaceDir}"
  '';

  # StateDirectory guarantees /var/lib/opencode-serve exists and is reachable
  # for the daemon, then chdir()es it into ${workspaceDir} BEFORE spawning ANY
  # of its exec commands — ExecStartPre included — so the unit cannot bootstrap
  # the very directory it needs to enter. Adjudicated on a pristine
  # generation by the VM test: first start and every restart until the tree
  # existed died with "status=200/CHDIR", ExecStartPre unable to rescue its
  # own chdir. createLayoutDirs above runs first (same targets and
  # ownership); the daemon nevertheless repeats the two install -d lines —
  # harmless, idempotent, and correct for every restart or upgrade scenario
  # where the tree already exists — then re-installs the generated config on
  # every start (declared state wins over drift; the sessions database lives
  # elsewhere, .local/share/opencode, so it is never touched by this).
  # Mode-boundary disclosure: systemd places the /var/lib/opencode-serve parent
  # at ITS OWN default 0755 — world-traversable, not world-readable — and the
  # module deliberately leaves it so; confidentiality of the sessions material
  # rests on the 0750 subdirectories these install -d steps lay down plus the
  # 0400 secret handed to the daemon, never on the parent's mode.
  initialiseLayout = pkgs.writeShellScript "opencode-serve-jail-init" ''
    set -euo pipefail
    install -d -m 0750 -o ${userName} -g ${groupName} \
      "${cfg.dataDir}/.config/opencode" \
      "${workspaceDir}"
    install -m 0640 -o ${userName} -g ${groupName} \
      ${opencodeConfig} \
      "${cfg.dataDir}/.config/opencode/opencode.jsonc"
  '';
in
{
  imports = [
    ../../options/modules/ai-jail
    ../../options/modules/opencode-serve-jail
  ];

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.passwordFile != null;
        message = "services.opencode-serve-jail.passwordFile must be set (agenix path holding OPENCODE_PASSWORD=<secret>): without a fixed password every restart regenerates it and breaks all paired mobile sessions.";
      }
      {
        assertion = config.programs.ai-jail.enable;
        message = "services.opencode-serve-jail.enable requires programs.ai-jail.enable (import the flake's ai-jail nixosModule): the daemon runs inside the ai-jail sandbox.";
      }
      {
        assertion = !cfg.tailscaleServe.enable || config.services.tailscale.enable;
        message = "services.opencode-serve-jail.tailscaleServe.enable requires the tailscale client enabled (import the flake's tailscale nixosModule): the HTTPS handler is the only intended ingress.";
      }
      {
        assertion =
          builtins.match "^(127\\.[0-9]+\\.[0-9]+\\.[0-9]+|::1|localhost)$" cfg.hostnameBind != null;
        message = "services.opencode-serve-jail.hostnameBind must stay on loopback (127.x/::1/localhost): ingress is tailnet-only via tailscale serve; binding wider would expose the unauthenticated-at-TCP-level agent API on every network the host joins.";
      }
    ];

    # Trio grouped under one systemd.services assignment with distinct leaf
    # keys, satisfying statix's repeated-key lint.
    systemd.services = {
      opencode-serve-jail = {
        description = "OpenCode serve daemon sandboxed by ai-jail (tailnet-fronted, loopback-bound)";

        # wantedBy on multi-user is load-bearing for boot (pitfall documented
        # in options/modules/halogen-flash-server); serve needs no network
        # ordering beyond local filesystems — the tailnet front is a separate
        # unit ordered against tailscaled.
        wantedBy = [ "multi-user.target" ];
        after = [
          "network.target"
          "${layoutUnit}.service"
        ];
        wants = [ "${layoutUnit}.service" ];

        serviceConfig = {
          ExecStart = runServer;
          ExecStartPre = initialiseLayout;
          Group = groupName;
          Restart = "always";
          RestartSec = "10s";
          # StateDirectory names the FIXED /var/lib/opencode-serve matching
          # users.users.<name>.home below; overriding cfg.dataDir elsewhere
          # requires revisiting this naming (known limitation, tracked).
          StateDirectory = "opencode-serve";
          TimeoutStopSec = "30s";
          Type = "simple";
          User = userName;
          WorkingDirectory = workspaceDir;
        };
      };

      "${layoutUnit}" = {
        description = "Prepare the ${cfg.dataDir} layout the jailed OpenCode daemon starts inside";

        serviceConfig = {
          # Declares the same StateDirectory as the daemon: systemd creates
          # /var/lib/opencode-serve per-declaring-unit, and this helper cannot
          # lean on the daemon's declaration when it must run BEFORE the daemon.
          StateDirectory = "opencode-serve";
          ExecStart = createLayoutDirs;
          Type = "oneshot";
        };
      };

      opencode-serve-jail-tailscale-serve = lib.mkIf cfg.tailscaleServe.enable {
        description = "Front the jailed OpenCode loopback port to the tailnet via tailscale serve (HTTPS at root, never funnel)";

        # tailscaled must be up AND the node registered (pre-auth join is
        # automatic) before a serve handler can be installed and certified.
        # on-failure restarts ride out first-boot registration delays;
        # `tailscale serve` redefinition is idempotent, so re-running each
        # boot is safe. Verify flag syntax against the deployed tailscale
        # version on-host — the serve CLI has shifted across releases.
        after = [
          "opencode-serve-jail.service"
          "tailscaled.service"
        ];
        wants = [ "tailscaled.service" ];
        wantedBy = [ "multi-user.target" ];

        serviceConfig = {
          ExecStart = "${pkgs.tailscale}/bin/tailscale serve --bg --https=${toString cfg.tailscaleServe.httpsPort} ${cfg.hostnameBind}:${toString cfg.port}";
          RemainAfterExit = true;
          Restart = "on-failure";
          RestartSec = "5s";
          Type = "oneshot";
        };
      };
    };

    users.groups.${groupName} = { };

    users.users.${userName} = {
      createHome = true;
      description = "OpenCode jailed serve daemon service user";
      group = groupName;
      home = cfg.dataDir;
      isSystemUser = true;
    };
  };
}
