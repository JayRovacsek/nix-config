{ self, ... }:
{
  imports = [ self.inputs.disko.nixosModules.default ];

  age = {
    identityPaths = [ "/agenix/id-ed25519-zfs-primary" ];
    secrets.zfs-fde-key.file = ../../secrets/zfs/dragonite-fde-key.age;
  };

  boot.zfs.forceImportRoot = false;

  # Paths interpolated from the canonical services.media.libraries record
  # rather than retyped (codified 2026-12-14): owner/group compositions are
  # unchanged — radarr/sonarr uid + media gid as before. The downloads line
  # also cites the record since the 2026-12-29 amendment registered its root;
  # music/nextcloud remain explicit literals pending owner-approved inclusion.
  systemd.tmpfiles.rules = with self.common.config.services; [
    "z ${media.libraries.downloads.path} 0750 ${toString deluge.users.deluge.uid} ${toString media.groups.media.gid} -"
    "z ${media.libraries.movies.path} 0750 ${toString radarr.users.radarr.uid} ${toString media.groups.media.gid} -"
    "z /srv/music 0750 ${toString lidarr.users.lidarr.uid} ${toString media.groups.media.gid} -"
    "z /srv/nextcloud 0750 ${toString nextcloud.users.users.nextcloud.uid} ${toString nextcloud.users.groups.nextcloud.gid} -"
    "z ${media.libraries.tv.path} 0750 ${toString sonarr.users.sonarr.uid} ${toString media.groups.media.gid} -"
  ];

  disko.devices = {
    disk = {
      wwn-0x5000c500c892b513 = {
        type = "disk";
        device = "/dev/disk/by-id/wwn-0x5000c500c892b513";
        content = {
          type = "gpt";
          partitions = {
            zfs = {
              size = "100%";
              content = {
                type = "zfs";
                pool = "tank";
              };
            };
          };
        };
      };
      wwn-0x5000c500c7db3a72 = {
        type = "disk";
        device = "/dev/disk/by-id/wwn-0x5000c500c7db3a72";
        content = {
          type = "gpt";
          partitions = {
            zfs = {
              size = "100%";
              content = {
                type = "zfs";
                pool = "tank";
              };
            };
          };
        };
      };
      wwn-0x5000c500e84f2745 = {
        type = "disk";
        device = "/dev/disk/by-id/wwn-0x5000c500e84f2745";
        content = {
          type = "gpt";
          partitions = {
            zfs = {
              size = "100%";
              content = {
                type = "zfs";
                pool = "tank";
              };
            };
          };
        };
      };
      wwn-0x5000c500e82a80a2 = {
        type = "disk";
        device = "/dev/disk/by-id/wwn-0x5000c500e82a80a2";
        content = {
          type = "gpt";
          partitions = {
            zfs = {
              size = "100%";
              content = {
                type = "zfs";
                pool = "tank";
              };
            };
          };
        };
      };
    };

    zpool = {
      tank = {
        type = "zpool";
        mode = "raidz";
        rootFsOptions = {
          "com.sun:auto-snapshot" = "false";
          acltype = "posixacl";
          atime = "off";
          compression = "zstd";
          encryption = "aes-256-gcm";
          keyformat = "passphrase";
          /*
            *
            This is hard-coded as a reference to config here causes infinite
            recursion. For now, the assumption of /run/agenix is relatively
            safe.
          */
          keylocation = "file:///run/agenix/zfs-fde-key";
          mountpoint = "none";
          relatime = "off";
          xattr = "sa";
        };

        datasets =
          builtins.foldl'
            (
              acc: dataset:
              acc
              // {
                ${dataset} = {
                  mountpoint = "/srv/${dataset}";
                  type = "zfs_fs";
                };
              }
            )
            { }
            [
              "containers"
              "databases"
              "downloads"
              "games"
              "isos"
              "logs"
              "movies"
              "music"
              "nextcloud"
              "osts"
              "storage"
              "tv"
            ];
      };
    };
  };

  services.smartd =
    let
      options = "-a -v 1,raw48:54 -v 7,raw48:54";
    in
    {
      devices = [

        {
          device = "/dev/disk/by-id/wwn-0x5000c500c892b513";
          inherit options;
        }
        {
          device = "/dev/disk/by-id/wwn-0x5000c500c7db3a72";
          inherit options;
        }
        {
          device = "/dev/disk/by-id/wwn-0x5000c500e84f2745";
          inherit options;
        }
        {
          device = "/dev/disk/by-id/wwn-0x5000c500e82a80a2";
          inherit options;
        }
      ];
    };
}
