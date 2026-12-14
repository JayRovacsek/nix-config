{
  config,
  lib,
  pkgs,
  self,
  ...
}:

let
  inherit (self.lib) merge;

  builder = self.common.users.builder {
    inherit config pkgs;
    modules = self.common.home-manager-module-sets.base;
  };

  jay = self.common.users.jay {
    inherit config pkgs;
    modules =
      (with self.common.home-manager-module-sets; hyprland-ironbar-desktop ++ ssh ++ ai)
      ++ (with self.homeManagerModules; [
        chromium
        discord
      ]);
  };

  user-configs = merge [
    builder
    jay
  ];
in
{
  inherit (user-configs) users home-manager;

  imports =
    (with self.nixosModules; [
      ../../modules/hardware/strix-halo
      ./disk-config.nix
      agenix
      ai-jail
      alloy
      amd-gpu
      bluetooth
      clamav
      fonts
      generations
      gnome-keyring
      gnupg
      greetd
      halogen-flash-server
      home-manager
      hyprland
      i18n
      lanzaboote-edk2-shell
      lix
      logging
      lorri
      nix
      nix-topology
      opencode-serve-jail
      openssh
      playstation-controller
      remote-builds
      ssh
      steam
      sudo
      systemd-boot
      systemd-networkd
      tailscale
      time
      timesyncd
      tmp-tmpfs
      tmux
      tuned-accelerator-performance
      udev
      zsh
    ])
    ++ (with self.inputs; [
      lanzaboote.nixosModules.lanzaboote
      nixos-hardware.nixosModules.framework-desktop-amd-ai-max-300-series
    ]);

  age = {
    identityPaths = [ "/agenix/id-ed25519-${config.networking.hostName}-primary" ];

    secrets = {
      # Dotenv-shaped OPENCODE_PASSWORD=<secret> fed to the jailed daemon via
      # ai-jail --env-from-file (never into the unit environment or journal).
      # Encrypting recipients and the rotation note live in
      # secrets/opencode-serve/default.nix. Owned by the service account so
      # only it (and root, during activation) can read the key material.
      opencode-serve-password = {
        file = ../../secrets/opencode-serve/password.age;
        group = "opencode-serve";
        mode = "0400";
        owner = "opencode-serve";
      };

      # Registration key joining this node as tag:ai on the headscale control
      # server (persistent join, ephemeral off — the tag side is seeded by
      # headscale's pre-auth configuration; the tailnet-only hard constraint
      # forbids funnel/openTunnel on this client). Group and mode are
      # supplied by the tailscale module (numeric gid "0" / 0400 when no
      # local headscale); owner falls through to the agenix default — hence
      # the bare file reference here.
      tailnet-preauth = {
        file = ../../secrets/tailscale/preauth-ai.age;
      };
    };
  };

  boot = {
    binfmt.emulatedSystems = [
      "aarch64-linux"
    ];

    initrd.availableKernelModules = [
      "nvme"
      "xhci_pci"
      "thunderbolt"
      "usbhid"
      "usb_storage"
      "sd_mod"
    ];

    # amdgpu comes from the amd-gpu module.
    kernelModules = [
      "kvm-amd"
    ];

    kernelPackages = pkgs.linuxPackages_7_3;

    lanzaboote = {
      enable = true;
      autoEnrollKeys.enable = true;
      autoGenerateKeys.enable = true;
      pkiBundle = "/var/lib/sbctl";
    };

    loader.systemd-boot.enable = lib.mkForce false;

    supportedFilesystems = [
      "ntfs"
    ];
  };

  environment = {
    # ROCm/graphics environment variables and packages come from the
    # amd-gpu and hardware/strix-halo modules; only host-specific values
    # are set here.
    sessionVariables.WLR_DRM_DEVICES = "/dev/dri/by-path/pci-0000:c3:00.0-card";

    systemPackages = with pkgs; [
      agenix
      curl
      dua
      sbctl
      dig
    ];
  };

  # fileSystems come from disk-config.nix via disko.

  hardware = {
    # enableRedistributableFirmware and the graphics stack come from the
    # amd-gpu module.
    amd-gpu.hsaOverrideGfxVersion = "11.5.1";

    cpu = {
      amd.updateMicrocode = lib.mkDefault config.hardware.enableRedistributableFirmware;
      profile = {
        cores = 16;
        speed = 20;
      };
    };
  };

  networking = {
    hostId = "ef26b1be";
    hostName = "missingno";
  };

  nixpkgs.hostPlatform = lib.mkDefault "x86_64-linux";

  programs = {
    # Host-side adjustment of the pinned ai-jail derivation: the upstream
    # Rust package predates meta.mainProgram, which lib.getExe (used to
    # resolve the sandbox binary by services.opencode-serve-jail) requires.
    # Same overrideAttrs idiom the option default itself uses; doCheck stays
    # false (upstream's command_path_env test needs /usr/bin/bwrap inside
    # the build sandbox, absent on NixOS builders) and only mainProgram is
    # stamped — any other meta field rides through untouched. Output
    # contents are identical; the proper long-term homes are an upstream
    # meta stamp or a getExe' resolution inside the module (advisory).
    ai-jail.package = self.inputs.ai-jail.packages.${pkgs.stdenv.hostPlatform.system}.default.overrideAttrs (
      old: {
        doCheck = false;
        meta = old.meta // {
          mainProgram = "ai-jail";
        };
      }
    );

    fuse.userAllowOther = true;
  };

  remoteBuilds = lib.mkForce {
    machineConfigs = [
      {
        hostName = "dragonite.local";
        maxJobs = 24;
        protocol = "ssh-ng";
        publicHostKey = "c3NoLWVkMjU1MTkgQUFBQUMzTnphQzFsWkRJMU5URTVBQUFBSVBWa1lSQVZjWTVNc1RzdGlMT2xHaDhmTlN1TW9UUzJYRHdwQ1h4QkUydjEgcm9vdEBkcmFnb25pdGUK";
        speedFactor = 48;
        sshUser = "builder";
        supportedFeatures = [
          "nixos-test"
          "benchmark"
          "big-parallel"
          "kvm"
        ];
        systems = [
          "x86_64-linux"
          "aarch64-linux"
        ];
      }
    ];
  };

  security.rtkit.enable = true;

  services = {
    # Always-on, loopback-bound OpenCode serve daemon for mobile pairing,
    # sandboxed by ai-jail. The tailscale serve front (tailscaleServe
    # defaults) rides on the tailscale module imported above: HTTPS at the
    # tailnet node root, funnel off, never public. Enablement and the
    # resolved age secret path are asserted to land in the SAME generation
    # (single config revision — no separate switch dance needed).
    opencode-serve-jail = {
      enable = true;
      passwordFile = config.age.secrets.opencode-serve-password.path;
    };

    pipewire = {
      enable = true;
      alsa = {
        enable = true;
        support32Bit = true;
      };
      pulse.enable = true;
      # If you want to use JACK applications, uncomment this
      # jack.enable = true;
    };

    pulseaudio.enable = false;

    # videoDrivers comes from the amd-gpu module.
    xserver.enable = true;
  };

  system.stateVersion = "26.05";

  systemd.services = {
    "autovt@tty1".enable = false;
    "getty@tty1".enable = false;
  };

  virtualisation.docker.enable = true;
}
