_: {
  defaultSystems = [
    "aarch64-darwin"
    "aarch64-linux"
    "x86_64-linux"
  ];

  # Shared host inventory (Phase 3 guest backend abstraction, plan §3/§7).
  # Fleet guests DECLARE their execution backend with
  #   backend = "container" | "microvm";
  # entries WITHOUT a backend attribute join no host fleet (the rest of this
  # attrset describes standalone hardware/services). Guests may also declare
  #   memoryMb = <positive int>;
  # an optional microvm RAM sizing hint that feeds the microvm-host adapter's
  # sizing seam and is reconciled against the guest's container.memoryMax cap
  # at eval time. Declaration order of the entries is load-bearing (host
  # adapters fold tmpfiles rules over it) — do not reorder.
  hosts = {
    alakazam = {
      hostname = "alakazam";
      ips = [
        {
          address = "192.168.1.221";
          fqdn = "alakazam.local";
        }
      ];
      publicHostKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIJfM3EoPc1OO0NDzgSxZ4vwfHFk3Abb50Kly47cUrNxX root@alakazam";
      shares = [ ];
    };
    bellsprout = {
      backend = "container";
      container = {
        cpuQuota = "200%";
        memoryMax = "2G";
      };
      hostname = "bellsprout";
      ips = [
        {
          address = "192.168.4.131";
          fqdn = "bellsprout.local";
        }
        {
          address = "192.168.4.131";
          fqdn = "sonarr.local";
        }
      ];
      macAddress = "02:42:c0:a8:04:83";
      # Declared library names expand through the guest-contract synthesis
      # into the shares below; the canonical roots are solely recorded at
      # services.media.libraries (standing owner-approved scope rule).
      mediaLibraries = [ "tv" ];
      shares = [
        {
          hostPath = "/var/lib/sonarr";
          isReadOnly = false;
          mountPoint = "/var/lib/sonarr";
          name = "sonarr";
        }
        {
          hostPath = "/srv/downloads";
          isReadOnly = false;
          mountPoint = "/srv/downloads";
          name = "downloads";
        }
      ];
      vlan = "download";
    };
    blinky-bed = {
      hostname = "blinky-bed";
      ips = [
        {
          address = "192.168.3.10";
          fqdn = "blinky-bed.local";
        }
      ];
      shares = [ ];
    };
    clefairy = {
      backend = "container";
      container = {
        cpuQuota = "300%";
        memoryMax = "3G";
      };
      hostname = "clefairy";
      ips = [
        {
          address = "192.168.40.2";
          fqdn = "clefairy.local";
        }
        {
          address = "192.168.40.2";
          fqdn = "unifi.local";
        }
        {
          address = "192.168.40.2";
          fqdn = "unifi";
        }
      ];
      isDnsServer = false;
      macAddress = "02:42:c0:a8:28:02";
      shares = [
        {
          hostPath = "/var/lib/unifi";
          isReadOnly = false;
          mountPoint = "/var/lib/unifi";
          name = "unifi";
        }
      ];
      vlan = "unifi";
    };
    dragonite = {
      hostname = "dragonite";
      ips = [
        {
          address = "192.168.1.220";
          fqdn = "dragonite.local";
        }
        {
          address = "192.168.5.4";
          fqdn = "jellyseerr.local";
        }
      ];
      isDnsServer = true;
      publicHostKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIPVkYRAVcY5MsTstiLOlGh8fNSuMoTS2XDwpCXxBE2v1 root@dragonite";
      shares = [ ];
    };
    goldeen = {
      backend = "container";
      container = {
        # NVENC/CUDA passthrough mirrors nidoking: DeviceAllow opens the
        # container's cgroup gate; nspawn's private /dev exposes just API
        # nodes, so each device is also bind-mounted via bindMounts below.
        allowedDevices = [
          {
            modifier = "rwm";
            node = "/dev/dri/card0";
          }
          {
            modifier = "rwm";
            node = "/dev/dri/renderD128";
          }
          {
            modifier = "rwm";
            node = "/dev/nvidia0";
          }
          {
            modifier = "rw";
            node = "/dev/nvidiactl";
          }
          {
            modifier = "rw";
            node = "/dev/nvidia-uvm";
          }
          {
            modifier = "rw";
            node = "/dev/nvidia-uvm-tools";
          }
          {
            modifier = "rw";
            node = "/dev/nvidia-modeset";
          }
        ];
        bindMounts = {
          dri = {
            hostPath = "/dev/dri";
            isReadOnly = false;
            mountPoint = "/dev/dri";
          };
          nvidia0 = {
            hostPath = "/dev/nvidia0";
            isReadOnly = false;
            mountPoint = "/dev/nvidia0";
          };
          "nvidia-uvm" = {
            hostPath = "/dev/nvidia-uvm";
            isReadOnly = false;
            mountPoint = "/dev/nvidia-uvm";
          };
          "nvidia-uvm-tools" = {
            hostPath = "/dev/nvidia-uvm-tools";
            isReadOnly = false;
            mountPoint = "/dev/nvidia-uvm-tools";
          };
          nvidiactl = {
            hostPath = "/dev/nvidiactl";
            isReadOnly = false;
            mountPoint = "/dev/nvidiactl";
          };
          "nvidia-modeset" = {
            hostPath = "/dev/nvidia-modeset";
            isReadOnly = false;
            mountPoint = "/dev/nvidia-modeset";
          };
          "opengl-driver" = {
            hostPath = "/run/opengl-driver";
            isReadOnly = true;
            mountPoint = "/run/opengl-driver";
          };
        };
        cpuQuota = "600%";
        memoryMax = "6G";
      };
      hostname = "goldeen";
      ips = [
        {
          address = "192.168.50.2";
          fqdn = "goldeen.local";
        }
        {
          address = "192.168.50.2";
          fqdn = "jellyfin.local";
        }
      ];
      macAddress = "02:42:c0:a8:32:02";
      # Declared library names expand through the guest-contract synthesis
      # into the shares below; the canonical roots are solely recorded at
      # services.media.libraries (standing owner-approved scope rule).
      mediaLibraries = [
        "movies"
        "tv"
      ];
      shares = [
        {
          hostPath = "/srv/music";
          isReadOnly = false;
          mountPoint = "/srv/music";
          name = "music";
        }
        {
          hostPath = "/srv/osts";
          isReadOnly = false;
          mountPoint = "/srv/osts";
          name = "osts";
        }
        {
          hostPath = "/var/cache/jellyfin";
          isReadOnly = false;
          mountPoint = "/var/cache/jellyfin";
          name = "cache";
        }
        {
          hostPath = "/var/lib/jellyfin";
          isReadOnly = false;
          mountPoint = "/var/lib/jellyfin";
          name = "jellyfin";
        }
      ];
      vlan = "media";
    };
    hoothoot = {
      backend = "container";
      container = {
        cpuQuota = "100%";
        memoryMax = "1G";
      };
      hostname = "hoothoot";
      ips = [
        {
          address = "192.168.11.2";
          fqdn = "hoothoot.local";
        }
        {
          address = "192.168.11.2";
          fqdn = "ntfy.local";
        }
      ];
      macAddress = "02:42:c0:a8:0b:02";
      shares = [
        {
          hostPath = "/var/lib/ntfy-sh";
          isReadOnly = false;
          mountPoint = "/var/lib/ntfy-sh";
          name = "ntfy";
        }
      ];
      vlan = "notify";
    };
    igglybuff = {
      backend = "container";
      container = {
        cpuQuota = "100%";
        memoryMax = "1G";
      };
      hostname = "igglybuff";
      ips = [
        {
          address = "192.168.6.8";
          fqdn = "igglybuff.local";
        }
      ];
      isDnsServer = true;
      macAddress = "02:42:c0:a8:06:08";
      shares = [ ];
      vlan = "dns";
    };
    ivysaur = {
      hostname = "ivysaur";
      ips = [
        {
          address = "192.168.1.5";
          fqdn = "ivysaur.local";
        }
      ];
      isDnsServer = true;
      shares = [ ];
    };
    jigglypuff = {
      hostname = "jigglypuff";
      ips = [
        {
          address = "192.168.6.4";
          fqdn = "jigglypuff.local";
        }
      ];
      shares = [ ];
    };
    jynx = {
      hostname = "jynx";
      ips = [
        {
          address = "192.168.8.61";
          fqdn = "jynx.local";
        }
      ];
      shares = [ ];
    };
    machop = {
      backend = "container";
      container = {
        cpuQuota = "200%";
        memoryMax = "2G";
      };
      hostname = "machop";
      ips = [
        {
          address = "192.168.4.133";
          fqdn = "machop.local";
        }
      ];
      macAddress = "02:42:c0:a8:04:85";
      shares = [
        {
          hostPath = "/srv/music";
          isReadOnly = false;
          mountPoint = "/srv/music";
          name = "music";
        }
        {
          hostPath = "/var/lib/lidarr";
          isReadOnly = false;
          mountPoint = "/var/lib/lidarr";
          name = "lidarr";
        }
        {
          hostPath = "/srv/downloads";
          isReadOnly = false;
          mountPoint = "/srv/downloads";
          name = "downloads";
        }
      ];
      vlan = "download";
    };
    magikarp = {
      hostname = "magikarp";
      ips = [
        {
          address = "192.168.25.2";
          fqdn = "magikarp.local";
        }
      ];
      macAddress = "02:42:c0:a8:19:02";
      shares = [ ];
      vlan = "headscale";
    };
    magnemite = {
      hostname = "magnemite";
      ips = [
        {
          address = "192.168.5.5";
          fqdn = "magnemite.local";
        }
      ];
      shares = [ ];
    };
    magneton = {
      hostname = "magneton";
      ips = [
        {
          address = "192.168.5.6";
          fqdn = "magneton.local";
        }
      ];
      shares = [ ];
    };
    mankey = {
      backend = "container";
      container = {
        cpuQuota = "200%";
        memoryMax = "8G";
      };
      hostname = "mankey";
      ips = [
        {
          address = "192.168.4.130";
          fqdn = "mankey.local";
        }
      ];
      macAddress = "02:42:c0:a8:04:82";
      shares = [
        {
          hostPath = "/var/lib/deluge";
          isReadOnly = false;
          mountPoint = "/var/lib/deluge";
          name = "deluge";
        }
        {
          hostPath = "/srv/downloads";
          isReadOnly = false;
          mountPoint = "/srv/downloads";
          name = "downloads";
        }
      ];
      vlan = "download";
    };
    meowth = {
      backend = "container";
      container = {
        cpuQuota = "200%";
        memoryMax = "2G";
      };
      hostname = "meowth";
      ips = [
        {
          address = "192.168.4.137";
          fqdn = "meowth.local";
        }
      ];
      macAddress = "02:42:c0:a8:04:89";
      shares = [
        {
          hostPath = "/var/lib/private/prowlarr";
          isReadOnly = false;
          mountPoint = "/var/lib/private/prowlarr";
          name = "prowlarr";
        }
      ];
      vlan = "download";
    };
    missingno = {
      hostname = "missingno";
      ips = [
        {
          address = "192.168.1.224";
          fqdn = "missingno.local";
        }
      ];
      shares = [ ];
    };
    mr-mime = {
      backend = "container";
      container = {
        cpuQuota = "300%";
        memoryMax = "8G";
      };
      hostname = "mr-mime";
      ips = [
        {
          address = "192.168.18.2";
          fqdn = "mr-mime.local";
        }
      ];
      macAddress = "02:42:c0:a8:12:02";
      shares = [
        {
          hostPath = "/srv/logs";
          isReadOnly = false;
          mountPoint = "/srv/logs";
          name = "log-data";
        }
        {
          hostPath = "/var/lib/grafana";
          isReadOnly = false;
          mountPoint = "/var/lib/grafana";
          name = "grafana";
        }
        {
          hostPath = "/var/lib/loki";
          isReadOnly = false;
          mountPoint = "/var/lib/loki";
          name = "loki";
        }
        {
          hostPath = "/var/lib/prometheus2";
          isReadOnly = false;
          mountPoint = "/var/lib/prometheus2";
          name = "prometheus";
        }
      ];
      vlan = "log";
    };
    natu = {
      backend = "container";
      container = {
        cpuQuota = "100%";
        memoryMax = "1G";
      };
      hostname = "natu";
      ips = [
        {
          address = "192.168.5.8";
          fqdn = "natu.local";
        }
      ];
      macAddress = "02:42:c0:a8:05:08";
      shares = [ ];
      vlan = "r-proxy";
    };
    nidoking = {
      backend = "container";
      container = {
        # NVENC/CUDA needs the full driver device set, not just nvidia0:
        # libcuda opens nvidiactl and nvidia-uvm before touching the GPU
        # itself (same set as modules/jellyfin). DeviceAllow only opens the
        # container's cgroup gate; nspawn's private /dev exposes just API
        # nodes, so each device is also bind-mounted via bindMounts below.
        allowedDevices = [
          {
            modifier = "rwm";
            node = "/dev/dri/card0";
          }
          {
            modifier = "rwm";
            node = "/dev/dri/renderD128";
          }
          {
            modifier = "rwm";
            node = "/dev/nvidia0";
          }
          {
            modifier = "rw";
            node = "/dev/nvidiactl";
          }
          {
            modifier = "rw";
            node = "/dev/nvidia-uvm";
          }
          {
            modifier = "rw";
            node = "/dev/nvidia-uvm-tools";
          }
          {
            modifier = "rw";
            node = "/dev/nvidia-modeset";
          }
        ];
        # Driver userspace (libcuda.so.1, libnvidia-encode.so.1) for the
        # cudaSupport ffmpeg build; dragonite's hardware.graphics provides
        # /run/opengl-driver on the host.
        bindMounts = {
          dri = {
            hostPath = "/dev/dri";
            isReadOnly = false;
            mountPoint = "/dev/dri";
          };
          "nvidia-uvm" = {
            hostPath = "/dev/nvidia-uvm";
            isReadOnly = false;
            mountPoint = "/dev/nvidia-uvm";
          };
          "nvidia-uvm-tools" = {
            hostPath = "/dev/nvidia-uvm-tools";
            isReadOnly = false;
            mountPoint = "/dev/nvidia-uvm-tools";
          };
          nvidiactl = {
            hostPath = "/dev/nvidiactl";
            isReadOnly = false;
            mountPoint = "/dev/nvidiactl";
          };
          "nvidia-modeset" = {
            hostPath = "/dev/nvidia-modeset";
            isReadOnly = false;
            mountPoint = "/dev/nvidia-modeset";
          };
          "opengl-driver" = {
            hostPath = "/run/opengl-driver";
            isReadOnly = true;
            mountPoint = "/run/opengl-driver";
          };
        };
        cpuQuota = "300%";
        memoryMax = "10G";
      };
      hostname = "nidoking";
      ips = [
        {
          address = "192.168.10.3";
          fqdn = "nidoking.local";
        }
        {
          address = "192.168.10.3";
          fqdn = "nextcloud.local";
        }
      ];
      macAddress = "02:42:c0:a8:0a:03";
      shares = [
        {
          hostPath = "/var/lib/nextcloud";
          isReadOnly = false;
          mountPoint = "/var/lib/nextcloud";
          name = "nextcloud";
        }
        {
          hostPath = "/srv/nextcloud";
          isReadOnly = false;
          mountPoint = "/srv/nextcloud";
          name = "nextcloud-data";
        }
        {
          hostPath = "/var/lib/mysql-nextcloud";
          isReadOnly = false;
          mountPoint = "/var/lib/mysql";
          name = "mysql";
        }
        {
          hostPath = "/srv/immich";
          isReadOnly = false;
          mountPoint = "/srv/immich";
          name = "immich";
        }
        {
          hostPath = "/var/lib/postgres-nidoking";
          isReadOnly = false;
          mountPoint = "/var/lib/postgresql";
          name = "postgres";
        }
      ];
      vlan = "nextcloud";
    };
    nidorina = {
      backend = "container";
      container = {
        cpuQuota = "200%";
        memoryMax = "3G";
      };
      hostname = "nidorina";
      ips = [
        {
          address = "192.168.5.3";
          fqdn = "nidorina.local";
        }
      ];
      macAddress = "02:42:c0:a8:05:03";
      shares = [
        {
          hostPath = "/var/lib/private/ddclient";
          isReadOnly = false;
          mountPoint = "/var/lib/private/ddclient";
          name = "ddclient";
        }
        {
          hostPath = "/var/lib/acme";
          isReadOnly = false;
          mountPoint = "/var/lib/acme";
          name = "acme";
        }
      ];
      vlan = "r-proxy";
    };
    nidorino = {
      backend = "container";
      container = {
        cpuQuota = "200%";
        memoryMax = "3G";
      };
      hostname = "nidorino";
      ips = [
        {
          address = "192.168.9.2";
          fqdn = "nidorino.local";
        }
        {
          address = "192.168.9.2";
          fqdn = "authelia.local";
        }
      ];
      macAddress = "02:42:c0:a8:09:02";
      shares = [
        {
          hostPath = "/var/lib/nidorino";
          isReadOnly = false;
          mountPoint = "/var/lib";
          name = "nidorino";
        }
      ];
      vlan = "auth";
    };
    oddish = {
      backend = "container";
      container = {
        cpuQuota = "200%";
        memoryMax = "2G";
      };
      hostname = "oddish";
      ips = [
        {
          address = "192.168.4.139";
          fqdn = "oddish.local";
        }
        {
          address = "192.168.4.139";
          fqdn = "bazarr.local";
        }
      ];
      macAddress = "02:42:c0:a8:04:8b";
      # Declared library names expand through the guest-contract synthesis
      # into the shares below; the canonical roots are solely recorded at
      # services.media.libraries (standing owner-approved scope rule).
      mediaLibraries = [
        "tv"
        "movies"
        "downloads"
      ];
      shares = [
        {
          hostPath = "/var/lib/bazarr";
          isReadOnly = false;
          mountPoint = "/var/lib/bazarr";
          name = "bazarr";
        }
      ];
      vlan = "download";
    };
    onix = {
      hostname = "onix";
      ips = [
        {
          address = "192.168.1.70";
          fqdn = "onix.local";
        }
      ];
      shares = [ ];
    };
    pfsense = {
      hostname = "pfsense";
      ips = [
        {
          address = "192.168.1.1";
          fqdn = "pfsense.local";
        }
      ];
      shares = [ ];
    };
    poliwag = {
      backend = "container";
      container = {
        cpuQuota = "200%";
        memoryMax = "2G";
      };
      hostname = "poliwag";
      ips = [
        {
          address = "192.168.4.132";
          fqdn = "poliwag.local";
        }
        {
          address = "192.168.4.132";
          fqdn = "radarr.local";
        }
      ];
      macAddress = "02:42:c0:a8:04:84";
      # Declared library names expand through the guest-contract synthesis
      # into the shares below; the canonical roots are solely recorded at
      # services.media.libraries (standing owner-approved scope rule).
      mediaLibraries = [ "movies" ];
      shares = [
        {
          hostPath = "/var/lib/radarr";
          isReadOnly = false;
          mountPoint = "/var/lib/radarr";
          name = "radarr";
        }
        {
          hostPath = "/srv/downloads";
          isReadOnly = false;
          mountPoint = "/srv/downloads";
          name = "downloads";
        }
      ];
      vlan = "download";
    };
    porygon = {
      backend = "container";
      container = {
        cpuQuota = "600%";
        extraFlags = [
          "--system-call-filter=keyctl"
          "--system-call-filter=bpf"
        ];
        memoryMax = "8G";
      };
      hostname = "porygon";
      ips = [
        {
          address = "192.168.17.2";
          fqdn = "porygon.local";
        }
        {
          address = "192.168.17.2";
          fqdn = "minecraft.local";
        }
        {
          address = "192.168.17.2";
          fqdn = "geo.hivebedrock.network";
        }
        {
          address = "192.168.17.2";
          fqdn = "hivebedrock.network";
        }
        {
          address = "192.168.17.2";
          fqdn = "play.inpvp.net";
        }
        {
          address = "192.168.17.2";
          fqdn = "mco.lbsg.net";
        }
        {
          address = "192.168.17.2";
          fqdn = "play.galaxite.net";
        }
        {
          address = "192.168.17.2";
          fqdn = "play.enchanted.gg";
        }
        {
          address = "192.168.17.2";
          fqdn = "palworld.local";
        }
        {
          address = "192.168.17.2";
          fqdn = "terraria.local";
        }
        {
          address = "192.168.17.2";
          fqdn = "valheim.local";
        }
      ];
      macAddress = "02:42:c0:a8:11:02";
      shares = [
        {
          hostPath = "/srv/games/servers/valheim/2026-valheim-server";
          isReadOnly = false;
          mountPoint = "/var/lib/valheim";
          name = "valheim";
        }
        {
          hostPath = "/var/lib/containers";
          isReadOnly = false;
          mountPoint = "/var/lib/containers";
          name = "containers";
        }
      ];
      vlan = "game";
    };
    slowpoke = {
      backend = "container";
      container = {
        cpuQuota = "300%";
        memoryMax = "3G";
      };
      hostname = "slowpoke";
      ips = [
        {
          address = "192.168.4.138";
          fqdn = "slowpoke.local";
        }
      ];
      macAddress = "02:42:c0:a8:04:8a";
      shares = [ ];
      vlan = "download";
    };
    smeargle = {
      backend = "container";
      container = {
        # NVENC/CUDA passthrough mirrors goldeen/weezing: DeviceAllow opens
        # the container's cgroup gate; nspawn's private /dev exposes just API
        # nodes, so each device is also bind-mounted via bindMounts below.
        allowedDevices = [
          {
            modifier = "rwm";
            node = "/dev/dri/card0";
          }
          {
            modifier = "rwm";
            node = "/dev/dri/renderD128";
          }
          {
            modifier = "rwm";
            node = "/dev/nvidia0";
          }
          {
            modifier = "rw";
            node = "/dev/nvidiactl";
          }
          {
            modifier = "rw";
            node = "/dev/nvidia-uvm";
          }
          {
            modifier = "rw";
            node = "/dev/nvidia-uvm-tools";
          }
          {
            modifier = "rw";
            node = "/dev/nvidia-modeset";
          }
        ];
        bindMounts = {
          dri = {
            hostPath = "/dev/dri";
            isReadOnly = false;
            mountPoint = "/dev/dri";
          };
          nvidia0 = {
            hostPath = "/dev/nvidia0";
            isReadOnly = false;
            mountPoint = "/dev/nvidia0";
          };
          "nvidia-uvm" = {
            hostPath = "/dev/nvidia-uvm";
            isReadOnly = false;
            mountPoint = "/dev/nvidia-uvm";
          };
          "nvidia-uvm-tools" = {
            hostPath = "/dev/nvidia-uvm-tools";
            isReadOnly = false;
            mountPoint = "/dev/nvidia-uvm-tools";
          };
          nvidiactl = {
            hostPath = "/dev/nvidiactl";
            isReadOnly = false;
            mountPoint = "/dev/nvidiactl";
          };
          "nvidia-modeset" = {
            hostPath = "/dev/nvidia-modeset";
            isReadOnly = false;
            mountPoint = "/dev/nvidia-modeset";
          };
          "opengl-driver" = {
            hostPath = "/run/opengl-driver";
            isReadOnly = true;
            mountPoint = "/run/opengl-driver";
          };
        };
        # Conservative bring-up ceilings (owner decision): generous for H3
        # weight staging; revisit from MEASURED telemetry, never guesswork
        # (mirrors the module's memoryCeilingMiB advisories-off stance).
        cpuQuota = "600%";
        memoryMax = "16G";
      };
      hostname = "smeargle";
      ips = [
        {
          address = "192.168.50.4";
          fqdn = "smeargle.local";
        }
      ];
      macAddress = "02:42:c0:a8:32:04";
      # Canonical MiniMax-H3 storage roots on dragonite's tank "storage"
      # dataset (recorded once at services.minimax-h3 — the guest mountPoints
      # deliberately mirror those paths so host and guest views cannot
      # drift). Models are read-only to the guest (sd-server stream-reads
      # them); outputs are the ONLY writable surface (the hardened unit's
      # ReadWritePaths).
      shares = [
        {
          hostPath = "/srv/storage/models";
          isReadOnly = true;
          mountPoint = "/srv/storage/models";
          name = "models";
        }
        {
          hostPath = "/srv/storage/outputs/minimax-h3";
          isReadOnly = false;
          mountPoint = "/srv/storage/outputs/minimax-h3";
          name = "outputs-minimax-h3";
        }
      ];
      vlan = "media";
    };
    # Resident Wazuh bundle (modules/wazuh-server over the pinned wazuh-nixos
    # input): manager + API + indexer + dashboard as a single guest — and the
    # fleet's FIRST microvm-backend guest (every fleet entry above it declares
    # backend = "container"; the rest describe standalone hardware/services
    # and join no fleet). Storage is PASS-THROUGH: the whole /srv/logs tree
    # rides in writable (the same host root mr-mime's log-data share uses),
    # while the bundle's TWO persistent surfaces are pinned onto SIBLING
    # SUBDIRECTORIES of it (services.wazuh.eventStorageDir and
    # services.wazuh.ossecStateDir, bound over the upstream modules'
    # /var/lib/wazuh-indexer and /var/ossec state paths respectively; both
    # created host-side with uid-passthrough-safe modes by dragonite's
    # tmpfiles seam) — alert history AND manager state (enrolment keys,
    # queues, backups) survive reboots on dragonite's disk. Only the package-
    # derived surfaces reset each boot (regenerated ossec.conf/api.yaml, the
    # credentials keystore, store-linked framework trees). Everything else in
    # the guest root is ephemeral tmpfs (adapter decision D5). Sizing:
    # memoryMb is a starting hint for the heaviest single-guest payload in
    # the fleet — revisit from MEASURED RSS telemetry at the first checkpoint
    # (balloon lever: modules/microvm-host defaultMem/memOverrides notes),
    # never guesswork.
    snorlax = {
      backend = "microvm";
      hostname = "snorlax";
      ips = [
        {
          address = "192.168.18.3";
          fqdn = "snorlax.local";
        }
      ];
      # Sizing-only declaration, no container limits at bring-up (weezing/
      # smeargle precedent: revisit from MEASURED telemetry, never guesswork).
      # With memoryMax absent, the adapter's cap-vs-size reconciliation skips
      # this guest — sizing lives at the memoryMb seam (qemu allocates it;
      # there is no cgroup cap to collide with).
      memoryMb = 4096;
      macAddress = "02:42:c0:a8:12:03";
      shares = [
        {
          hostPath = "/srv/logs";
          isReadOnly = false;
          mountPoint = "/srv/logs";
          name = "log-data";
        }
      ];
      vlan = "log";
    };
    staryu = {
      backend = "container";
      container = {
        cpuQuota = "200%";
        memoryMax = "2G";
      };
      hostname = "staryu";
      ips = [
        {
          address = "192.168.5.7";
          fqdn = "staryu.local";
        }
      ];
      macAddress = "02:42:c0:a8:05:07";
      shares = [
        {
          hostPath = "/var/lib/staryu";
          isReadOnly = false;
          mountPoint = "/var/lib";
          name = "staryu";
        }
      ];
      vlan = "r-proxy";
    };
    tentacruel = {
      backend = "container";
      container = {
        cpuQuota = "200%";
        memoryMax = "2G";
      };
      hostname = "tentacruel";
      ips = [
        {
          address = "192.168.12.2";
          fqdn = "tentacruel.local";
        }
        {
          address = "192.168.12.2";
          fqdn = "home-assistant.local";
        }
      ];
      macAddress = "02:42:c0:a8:0c:02";
      shares = [
        {
          hostPath = "/var/lib/hass";
          isReadOnly = false;
          mountPoint = "/var/lib/hass";
          name = "home-assistant";
        }
        {
          hostPath = "/var/lib/tentacruel/var/log";
          isReadOnly = false;
          mountPoint = "/var/log";
          name = "logs";
        }
      ];
      vlan = "hass";
    };
    tv = {
      hostname = "tv";
      ips = [
        {
          address = "192.168.3.2";
          fqdn = "tv.local";
        }
      ];
      shares = [ ];
    };
    ubiquiti_ap = {
      hostname = "ubiquiti_ap";
      ips = [
        {
          address = "192.168.1.3";
          fqdn = "ubiquiti_ap.local";
        }
      ];
      shares = [ ];
    };
    victreebel = {
      hostname = "victreebel";
      ips = [
        {
          address = "192.168.7.12";
          fqdn = "victreebel.local";
        }
      ];
      shares = [ ];
    };
    vileplume = {
      hostname = "vileplume";
      ips = [
        {
          address = "192.168.7.15";
          fqdn = "vileplume.local";
        }
      ];
      shares = [ ];
    };
    wartortle = {
      hostname = "wartortle";
      ips = [
        {
          address = "192.168.1.6";
          fqdn = "wartortle.local";
        }
      ];
      isDnsServer = true;
      shares = [ ];
    };
    weezing = {
      backend = "container";
      container = {
        # NVENC/CUDA passthrough mirrors goldeen/nidoking: DeviceAllow opens
        # the container's cgroup gate; nspawn's private /dev exposes just API
        # nodes, so each device is also bind-mounted via bindMounts below.
        allowedDevices = [
          {
            modifier = "rwm";
            node = "/dev/dri/card0";
          }
          {
            modifier = "rwm";
            node = "/dev/dri/renderD128";
          }
          {
            modifier = "rwm";
            node = "/dev/nvidia0";
          }
          {
            modifier = "rw";
            node = "/dev/nvidiactl";
          }
          {
            modifier = "rw";
            node = "/dev/nvidia-uvm";
          }
          {
            modifier = "rw";
            node = "/dev/nvidia-uvm-tools";
          }
          {
            modifier = "rw";
            node = "/dev/nvidia-modeset";
          }
        ];
        bindMounts = {
          dri = {
            hostPath = "/dev/dri";
            isReadOnly = false;
            mountPoint = "/dev/dri";
          };
          nvidia0 = {
            hostPath = "/dev/nvidia0";
            isReadOnly = false;
            mountPoint = "/dev/nvidia0";
          };
          "nvidia-uvm" = {
            hostPath = "/dev/nvidia-uvm";
            isReadOnly = false;
            mountPoint = "/dev/nvidia-uvm";
          };
          "nvidia-uvm-tools" = {
            hostPath = "/dev/nvidia-uvm-tools";
            isReadOnly = false;
            mountPoint = "/dev/nvidia-uvm-tools";
          };
          nvidiactl = {
            hostPath = "/dev/nvidiactl";
            isReadOnly = false;
            mountPoint = "/dev/nvidiactl";
          };
          "nvidia-modeset" = {
            hostPath = "/dev/nvidia-modeset";
            isReadOnly = false;
            mountPoint = "/dev/nvidia-modeset";
          };
          "opengl-driver" = {
            hostPath = "/run/opengl-driver";
            isReadOnly = true;
            mountPoint = "/run/opengl-driver";
          };
        };
        # Owner decision (2026-12-13 gate): no cpuQuota/memoryMax at bring-up;
        # revisit only if UAT/post-deploy measurement shows starvation on dragonite.
        # Authority: docs/superpowers/plans/2026-12-13-tdarr-controller-worker-split.md §D4.
      };
      hostname = "weezing";
      # Projection in the container-host party roster inherits macAddress,
      # vlan and shares unconditionally — all three MUST be present.
      # mediaLibraries is the optional library expansion declared below.
      ips = [
        {
          address = "192.168.50.3";
          fqdn = "weezing.local";
        }
      ];
      macAddress = "02:42:c0:a8:32:03";
      # Declared library names expand through the guest-contract synthesis
      # into the shares below; the canonical roots are solely recorded at
      # services.media.libraries (standing owner-approved scope rule).
      mediaLibraries = [
        "movies"
        "tv"
      ];
      shares = [
        {
          hostPath = "/var/lib/tdarr";
          isReadOnly = false;
          mountPoint = "/var/lib/tdarr";
          name = "tdarr";
        }
      ];
      vlan = "media";
    };
    wigglytuff = {
      hostname = "wigglytuff";
      ips = [
        {
          address = "192.168.3.4";
          fqdn = "wigglytuff.local";
        }
      ];
      shares = [ ];
    };
  };

  networks = [
    {
      name = "iot";
      vlan-tag = 3;
    }
    {
      name = "download";
      vlan-tag = 4;
    }
    {
      name = "r-proxy";
      vlan-tag = 5;
    }
    {
      name = "dns";
      vlan-tag = 6;
    }
    {
      name = "media";
      vlan-tag = 50;
    }
    {
      name = "wlan";
      vlan-tag = 8;
    }
    {
      name = "auth";
      vlan-tag = 9;
    }
    {
      name = "nextcloud";
      vlan-tag = 10;
    }
    {
      name = "notify";
      vlan-tag = 11;
    }
    {
      name = "hass";
      vlan-tag = 12;
    }
    {
      name = "game";
      vlan-tag = 17;
    }
    {
      name = "log";
      vlan-tag = 18;
    }
    {
      name = "headscale";
      vlan-tag = 25;
    }
    {
      name = "unifi";
      vlan-tag = 40;
    }
  ];

  services = {
    # Anti-bot gateway identity (natu container). Single-instance topology
    # (owner ruling, December 2026): one Anubis challenges every gated
    # service, then hairpins passed traffic to nidorina's internal dispatcher
    # (services.nginx.ipv4) for the authelia-scoped final hop — web ->
    # anubis -> authelia -> endpoint. The retired per-service anubisGate
    # { port, metricsPort } allocations are gone; opt-in is now the boolean
    # anubisGate = true on each gated service, and the canonical listener
    # ports live here (4450/4451 reclaim the first pair of the old ledger;
    # the dispatcher port was swept for collisions across the inventory).
    anubis = {
      bind-network = "tcp";
      dispatcherPort = 9081;
      ipv4 = "192.168.5.8";
      metrics-bind-network = "tcp";
      metricsPort = 4451;
      port = 4450;
      protocol = "http";
    };
    authelia = rec {
      address = "tcp://0.0.0.0:${builtins.toString port}/${subdomain}";
      authelia = false;
      ipv4 = "192.168.9.2";
      port = 9091;
      protocol = "http";
      subdomain = "authelia";
    };
    bazarr = {
      anubisGate = true;
      authelia = true;
      ipv4 = "192.168.4.139";
      port = 6767;
      protocol = "http";
      subdomain = "bazarr";
      users = {
        bazarr = {
          group = "media";
          isSystemUser = true;
          name = "bazarr";
          uid = 400;
        };
      };
    };
    bedrock-connect = {
      ipv4 = "192.168.17.2";
      port = 19134;
    };
    binarycache = {
      authelia = false;
      ipv4 = "192.168.1.220";
      port = 5000;
      protocol = "http";
      subdomain = "binarycache";
    };
    blocky = {
      authelia = false;
      ipv4 = null;
      nodes = [
        "192.168.1.220"
        "192.168.6.4"
        "192.168.6.8"
      ];
      port = 53;
      protocol = "dns";
      subdomain = null;
    };
    cadvisor = {
      port = 8082;
    };
    cicd = {
      authelia = false;
      ipv4 = "192.168.5.6";
      port = 8010;
      protocol = "http";
      subdomain = "cicd";
    };
    code = {
      authelia = true;
      ipv4 = "192.168.1.220";
      port = 3001;
      protocol = "http";
      subdomain = "code";
    };
    deluge = {
      anubisGate = true;
      authelia = true;
      ipv4 = "192.168.4.130";
      port = 8112;
      protocol = "http";
      subdomain = "deluge";
      users = {
        deluge = {
          group = "media";
          isSystemUser = true;
          name = "deluge";
          uid = 83;
        };
      };
    };
    exporters-node = {
      port = 9100;
    };
    firefox-syncserver = {
      authelia = false;
      ipv4 = "192.168.5.7";
      port = 5002;
      protocol = "http";
      subdomain = "firefox-syncserver";
    };
    flaresolverr = {
      authelia = false;
      ipv4 = "192.168.4.138";
      port = 8191;
      protocol = "http";
      subdomain = "flaresolverr";
    };
    grafana = {
      anubisGate = true;
      authelia = true;
      ipv4 = "192.168.18.2";
      port = 3002;
      protocol = "http";
      subdomain = "grafana";
    };
    harmonia = {
      authelia = false;
      ipv4 = "192.168.1.220";
      port = 5001;
      protocol = "http";
      subdomain = "binarycache";
    };
    headscale = {
      authelia = false;
      base_domain = "rovacsek.com.internal";
      derpServerStunPort = 3478;
      grpcPort = 50443;
      ipv4 = "192.168.25.2";
      metricsPort = 9090;
      port = 8080;
      protocol = "http";
      publicDomain = "rovacsek.com";
      subdomain = "headscale";
    };
    home-assistant = {
      authelia = false;
      ipv4 = "192.168.12.2";
      port = 8123;
      protocol = "http";
      subdomain = "home-assistant";
    };
    jellyfin = {
      authelia = false;
      https-port = 8920;
      ipv4 = "192.168.50.2";
      port = 8096;
      protocol = "http";
      subdomain = "jellyfin";
      users = {
        jellyfin = {
          createHome = false;
          description = "User account generated for running a specific service";
          extraGroups = [
            "video"
            "render"
          ];
          isSystemUser = true;
          uid = 998;
        };
      };
    };
    # llama.cpp router (modules/llama-cpp) on missingno. Loopback-only, so
    # no firewall rule or IP identity is needed; the port avoids 8080
    # (headscale), 11434 (ollama client convention in
    # home-manager-modules/ollama) and 11435 (halogen-flash-server).
    llama-cpp = {
      # Model identity advertised by the router preset alias (modules/llama-cpp)
      # and consumed verbatim by the opencode provider
      # (home-manager-modules/opencode), so the two can never drift.
      modelName = "unsloth/MiniMax-H3";
      port = 11436;
    };
    lidarr = {
      anubisGate = true;
      authelia = true;
      ipv4 = "192.168.4.133";
      port = 8686;
      protocol = "http";
      subdomain = "lidarr";
      users = {
        lidarr = {
          group = "media";
          isSystemUser = true;
          name = "lidarr";
          uid = 306;
        };
      };
    };
    loki = {
      authelia = false;
      ipv4 = "192.168.18.2";
      port = 3100;
      protocol = "http";
      push-api = "loki/api/v1/push";
      subdomain = "loki";
      user = {
        gid = 401;
        uid = 401;
      };
    };
    media = {
      groups = {
        media = {
          gid = 10002;
          members = [
            "jellyfin"
            "media"
            "jay"
          ];
        };
      };
      # Canonical media-library roots: the SOLE site recording these host
      # paths. Consumed by the guest-contract share synthesis (via each
      # guest's mediaLibraries declaration) and by dragonite's host tmpfiles
      # z-lines. Attrs keyed by name, alphabetical; further libraries join
      # only as deliberate owner-approved amendments (standing scope rule).
      # Latest: downloads, amended 2026-12-29 to let the oddish (bazarr)
      # guest-contract synthesis publish its matching share.
      libraries = {
        downloads = {
          path = "/srv/downloads";
        };
        movies = {
          path = "/srv/movies";
        };
        tv = {
          path = "/srv/tv";
        };
      };
      users = {
        media = {
          group = "media";
          isSystemUser = true;
          uid = 10002;
        };
      };
    };
    minecraft = {
      bedrock-port = 19133;
      ipv4 = "192.168.17.2";
      java-port = 25565;
      subdomain = "minecraft";
    };
    # Resident MiniMax-H3 Ref2VA generator (modules/minimax-h3) running as the
    # smeargle container guest on dragonite's media VLAN. IDENTITY record
    # only: port and storage roots are consumed as option defaults in
    # options/modules/minimax-h3 (tdarr precedent); authelia/protocol/
    # subdomain ride along for registry symmetry (no consumer yet).
    # Per-host POLICY — enable, the non-loopback bind + allowExternalBindAck
    # interlock — stays with the consuming host: a loopback-only install
    # keeps the module default, while smeargle publishes on the LAN. The API
    # carries NO authentication; reachability beyond the media VLAN is a
    # pfsense inter-VLAN policy decision, never a module concern. Fleet DNS
    # (smeargle.local) rides on hosts.smeargle.ips automatically via blocky;
    # known_hosts coverage begins only if/when the guest declares a
    # publicHostKey (none at bring-up — its ephemeral host key rotates each
    # boot, matching most guests).
    minimax-h3 = {
      authelia = false;
      ipv4 = "192.168.50.4"; # equals smeargle container ips.address
      modelsDir = "/srv/storage/models";
      outputsDir = "/srv/storage/outputs/minimax-h3";
      port = 1234;
      protocol = "http";
      subdomain = "minimax-h3";
    };
    nextcloud = {
      anubisGate = true;
      authelia = false;
      hostName = "nextcloud.rovacsek.com";
      ipv4 = "192.168.10.3";
      port = 443;
      protocol = "https";
      subdomain = "nextcloud";
      users = {
        groups = {
          nextcloud = {
            gid = 10003;
          };
        };
        users = {
          nextcloud = {
            uid = 988;
          };
        };
      };
    };
    nginx = {
      authelia = false;
      ipv4 = "192.168.5.3";
    };
    ntfy = {
      authelia = false;
      ipv4 = "192.168.11.2";
      port = 80;
      protocol = "http";
      subdomain = "ntfy";
    };
    openssh = {
      public-keys = [
        "sk-ssh-ed25519@openssh.com AAAAGnNrLXNzaC1lZDI1NTE5QG9wZW5zc2guY29tAAAAIMO6FTToBOIByP9uVP2Ke2jGD/ESxPcXEMhvR7unukNGAAAABHNzaDo= jay@rovacsek.com"
        "sk-ssh-ed25519@openssh.com AAAAGnNrLXNzaC1lZDI1NTE5QG9wZW5zc2guY29tAAAAINNGQz3ekO1q/DrxuhP7Ck3TnP9V4ooF5vo8ibFWKKqFAAAABHNzaDo= jay@rovacsek.com"
        "sk-ssh-ed25519@openssh.com AAAAGnNrLXNzaC1lZDI1NTE5QG9wZW5zc2guY29tAAAAIDuG5e8MReihLwtKk3/rbXcZKNfiapcqAhWu//fC0aMKAAAABHNzaDo= jay@rovacsek.com"
        "sk-ssh-ed25519@openssh.com AAAAGnNrLXNzaC1lZDI1NTE5QG9wZW5zc2guY29tAAAAILDjbVDfVzpcxnx9fl4pBr6eKAJdSyX4JLyBK02N9YeFAAAABHNzaDo= jay@rovacsek.com"
      ];
    };
    openvpn = {
      port = 1194;
      protocol = "udp";
    };
    palworld = {
      authelia = false;
      ipv4 = "192.168.17.2";
      port = 8211;
      subdomain = "palworld";
    };
    pfsense = {
      authelia = true;
      ipv4 = "192.168.1.1";
      port = 443;
      protocol = "https";
      subdomain = "pfsense";
    };
    prometheus = {
      authelia = false;
      ipv4 = "192.168.18.2";
      port = 9092;
      protocol = "http";
      subdomain = "prometheus";
      write-api = "api/v1/write";
    };
    prowlarr = {
      anubisGate = true;
      authelia = true;
      ipv4 = "192.168.4.137";
      port = 9696;
      protocol = "http";
      subdomain = "prowlarr";
    };
    radarr = {
      anubisGate = true;
      authelia = true;
      ipv4 = "192.168.4.132";
      port = 7878;
      protocol = "http";
      subdomain = "radarr";
      users = {
        radarr = {
          group = "media";
          isSystemUser = true;
          name = "radarr";
          uid = 275;
        };
      };
    };
    seerr = {
      anubisGate = true;
      authelia = false;
      ipv4 = "192.168.1.220";
      port = 5055;
      protocol = "http";
      subdomain = "jellyseerr";
    };
    sonarr = {
      anubisGate = true;
      authelia = true;
      ipv4 = "192.168.4.131";
      port = 9999;
      protocol = "http";
      subdomain = "sonarr";
      users = {
        sonarr = {
          group = "media";
          isSystemUser = true;
          name = "sonarr";
          uid = 274;
        };
      };
    };
    tdarr = {
      # Owner decision (2026-12-13 gate): LAN-trust bring-up; Authelia flip later per plan §D6.
      authelia = false;
      ipv4 = "192.168.50.3"; # equals weezing container ips.address
      port = 8266; # API (upstream default serverPort)
      protocol = "http";
      subdomain = "tdarr";
      users = {
        tdarr = {
          group = "media"; # servarr-suite precedent
          isSystemUser = true;
          name = "tdarr";
          uid = 100;
        };
      };
      webui-port = 8265;
    };
    telegraf = {
      output = {
        prometheus = {
          port = 9273;
        };
      };
    };
    unifi = {
      authelia = true;
      ipv4 = "192.168.40.2";
      port = 8443;
      protocol = "https";
      subdomain = "unifi";
      users = {
        groups = {
          unifi = {
            gid = 976;
          };
        };
        users = {
          unifi = {
            uid = 977;
          };
        };
      };
    };
    valheim = {
      authelia = false;
      groups = {
        valheim = {
          gid = 10105;
          members = [
            "valheim"
          ];
        };
      };
      ipv4 = "192.168.17.2";
      ports = [
        2456
        2457
      ];
      protocol = "udp";
      subdomain = "valheim";
      users = {
        valheim = {
          group = "valheim";
          isSystemUser = true;
          uid = 10105;
        };
      };
    };
    # Wazuh bundle identity (modules/wazuh-server guest on hosts.snorlax;
    # ipv4 equals snorlax's ips.address — the canonical guest address). The
    # upstream wazuh-nixos modules carry these defaults themselves; this
    # record pins them ONCE site-wide so the server listeners, the indexer/
    # dashboard wiring and every future adopting agent cannot drift.
    # eventStorageDir / ossecStateDir: canonical SUBDIRECTORIES of the shared
    # /srv/logs root where the bundle parks its two persistent surfaces —
    # indexer alert history and the manager's /var/ossec state tree (see
    # modules/wazuh-server's persistence binds; the guest root itself is
    # ephemeral tmpfs). Siblings by owner decision, so no stray directory
    # ever appears inside OpenSearch's path.data.
    # authelia = false at bring-up: the dashboard speaks https natively and
    # binds loopback-first; proxy/Authelia exposure is a deliberate
    # follow-up (the record's keys ride along for registry symmetry).
    wazuh = {
      agentPort = 1514;
      apiPort = 55000;
      authelia = false;
      enrollmentPort = 1515;
      eventStorageDir = "/srv/logs/wazuh";
      indexerPort = 9200;
      ipv4 = "192.168.18.3";
      ossecStateDir = "/srv/logs/wazuh-ossec";
      port = 5601;
      protocol = "https";
      subdomain = "wazuh";
    };
  };
}
