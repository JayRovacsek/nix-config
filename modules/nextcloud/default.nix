{
  config,
  pkgs,
  lib,
  self,
  ...
}:
let
  zfsBootSupported =
    (lib.filterAttrs (n: v: n == "zfs" && v) config.boot.supportedFilesystems) != { };

  zfsServiceSupported =
    config.services.zfs.autoScrub.enable || config.services.zfs.autoSnapshot.enable;

  package = pkgs.nextcloud35;

  inherit (self.lib) certificates;
  certificate-lib = certificates pkgs;
  inherit (certificate-lib) generate-self-signed;

  cert = generate-self-signed "nextcloud.rovacsek.com";
in
{
  imports = [ self.inputs.nuschtos-modules.nixosModule ];

  age = {
    identityPaths = [ "/agenix/id-ed25519-nextcloud-primary" ];

    secrets = {
      nextcloud-exporter-token = {
        file = ../../secrets/nextcloud/exporter-token.age;
        mode = "0400";
        owner = config.services.prometheus.exporters.nextcloud.user;
      };
      nextcloud-secret-file = {
        file = ../../secrets/nextcloud/secret-file.age;
        mode = "0400";
        owner = "nextcloud";
      };
    };
  };

  environment.systemPackages = with pkgs; [
    ffmpeg-full
    nodejs_24
  ];

  networking.firewall.allowedTCPPorts = [
    80
    443
  ];

  # Trust the self-signed certificate so go-vod's health check (nc_url in
  # settings below) verifies when connecting back over HTTPS.
  security.pki.certificates = [ (builtins.readFile "${cert}/share/self-signed.crt") ];

  services = {
    # Tunings addressing the Nextcloud admin "Database checks" findings:
    # enable the slow query log, lower the threshold so problematic queries
    # are caught earlier, and enlarge the InnoDB redo log to reduce checkpoint
    # pressure. innodb_log_file_size requires a service restart to take
    # effect; MySQL recreates the redo log files on the next clean start.
    mysql.settings.mysqld = {
      innodb_buffer_pool_size = "2G";
      innodb_log_file_size = "256M";
      long_query_time = "2";
      slow_query_log = "ON";
    };

    nextcloud = {
      inherit (self.common.config.services.nextcloud) hostName;
      inherit package;

      enable = true;
      enableImagemagick = true;

      appstoreEnable = true;

      autoUpdateApps.enable = true;

      configureMemories = true;

      configureRedis = true;

      # The previewgenerator app in extraApps below is inert on its own: the
      # NuschtOS module gates all of its companion machinery — the 10-minute
      # `preview:pre-generate` timer, the boot-time size-setup oneshot and
      # the ffmpeg PATH injection into the php-fpm pool — behind
      # configurePreviewSettings, which defaults to imaginary.enable (off
      # here). Without it, thumbnails rode solely on Nextcloud core's lazy
      # generation queue, which stalled around 2026-12-18/20: every newer
      # upload persisted but stayed thumbnail-less (chronic core/preview 404s,
      # Memories spinning forever on jobs that never ran, phone clients
      # reporting files "not uploaded"). Enable the full pipeline.
      configurePreviewSettings = true;

      config.dbtype = "mysql";

      database.createLocally = true;

      datadir = "/var/lib/nextcloud";

      extraApps = {
        inherit (package.packages.apps)
          calendar
          contacts
          files_automatedtagging
          oidc_login
          recognize
          twofactor_webauthn
          ;
      };

      home = "/var/lib/nextcloud";

      https = true;

      maxUploadSize = "20G";

      # The nixpkgs default (120 s) caps how long the guest nginx will wait
      # on php-fpm for a response. Multi-gigabyte InstantUpload videos
      # (January 2027 audit: WAN transfers occupying connections up to
      # ~532 s, with a 408/400/499 failure storm on VID_* PUTs) can spend
      # minutes in the post-spool move/DB-write phase; align with the
      # front-door timers in nidorina's nextcloud-app-extra so neither hop
      # snaps a transfer the other still considers healthy.
      fastcgiTimeout = 600;

      nginx.enableFastcgiRequestBuffering = true;

      phpOptions = {
        catch_workers_output = "yes";
        "date.timezone" = config.time.timeZone;
        display_errors = "stderr";
        error_reporting = "E_ALL & ~E_DEPRECATED & ~E_STRICT";
        expose_php = "Off";
        max_execution_time = "3600";
        max_input_time = "3600";
        "opcache.enable_cli" = "1";
        "opcache.fast_shutdown" = "1";
        "opcache.interned_strings_buffer" = "64";
        "opcache.jit" = "1255";
        "opcache.jit_buffer_size" = "256M";
        "opcache.max_accelerated_files" = "150000";
        "opcache.memory_consumption" = "256";
        "opcache.revalidate_freq" = "60";
        "opcache.save_comments" = "1";
        "openssl.cafile" = "${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt";
        output_buffering = "0";
        short_open_tag = "Off";
      };

      # Secret options which will be appended to Nextcloud’s config.php file
      # (written as JSON, in the same form as the services.nextcloud.
      # extraOptions option), for example {"redis":{"password":"secret"}}.
      secretFile = config.age.secrets.nextcloud-secret-file.path;

      settings = {
        # OIDC
        allow_user_to_change_display_name = false;

        datadirectory = "/srv/nextcloud";

        default_locale = "en_AU";

        enabledPreviewProviders = [
          "OC\\Preview\\BMP"
          "OC\\Preview\\GIF"
          "OC\\Preview\\JPEG"
          "OC\\Preview\\PNG"
          "OC\\Preview\\HEIC"
          "OC\\Preview\\Image"
          "OC\\Preview\\HEIC"
          "OC\\Preview\\TIFF"
          "OC\\Preview\\Movie"
        ];

        "files.chunked_upload.max_size" = 0;

        log_type = "file";

        loglevel = 2;

        lost_password_link = "disabled";

        maintenance_window_start = "12";

        "memcache.local" = ''\OC\Memcache\Redis'';

        "memories.exiftool" = "${pkgs.exiftool}/bin/exiftool";

        # jellyfin-ffmpeg carries the tonemap_cuda filter memories uses for
        # HDR tone-mapping (the admin panel toggle); nvenc support comes from
        # the cudaSupport build plus the /run/opengl-driver bind mount.
        "memories.vod.ffmpeg" = "${pkgs.jellyfin-ffmpeg}/bin/ffmpeg";

        "memories.vod.ffprobe" = "${pkgs.jellyfin-ffmpeg}/bin/ffprobe";

        # Use the real hostname over HTTPS: the vhost's forceSSL redirect
        # turns http://localhost:80 into https://localhost, which go-vod's
        # health check cannot verify. The cert is trusted via security.pki
        # above.
        "memories.vod.nc_url" = "https://${config.services.nextcloud.hostName}";

        "memories.vod.nvenc" = true;

        ## If you get your groups from the oidc_login_attributes; you might want
        ## to create them if they are not already existing; Default is `false`.
        oidc_create_groups = true;

        ## Use an alternative login page
        ## This page will be php-included instead of a redirect if specified
        ## For example; setting it to `assets/login.php` will use that file
        ## in the nextcloud base directory
        ## Note: the PHP variable $OIDC_LOGIN_URL is available for redirect URI
        ## Note: you may want to try setting `oidc_login_logout_url` to your
        ## base URL if you face issues regarding re-login after logout
        oidc_login_alt_login_page = false;

        oidc_login_attributes = {
          groups = "groups";
          id = "preferred_username";
          is_admin = "is_nextcloud_admin";
          mail = "email";
          name = "name";
        };

        ## Automatically redirect the login page to the provider
        oidc_login_auto_redirect = false;

        ## Login button text
        oidc_login_button_text = "Log in with Authelia";

        ## Client ID and secret registered with the provider
        oidc_login_client_id = "nextcloud";

        ## Code challenge method for PKCE flow. Recommended for enhanced security.
        ## Possible values are:
        ##	- "S256"
        ##	- "plain"
        ## The default value is empty; which won"t apply the PKCE flow.
        oidc_login_code_challenge_method = "S256";

        ## Default group to add users to (optional; defaults to nothing)
        oidc_login_default_group = "oidc";

        ## Disable creation of users new to Nextcloud from OIDC login.
        ## A user may be known to the IdP but not (yet) known to Nextcloud.
        ## This setting controls what to do in this case.
        ## - "true" (default): if the user authenticates to the IdP but is not known to Nextcloud;
        ##     then they will be returned to the login screen and not allowed entry;
        ## - "false": if the user authenticates but is not yet known to Nextcloud;
        ##     then the user will be automatically created; note that with this setting;
        ##     you will be allowing (or relying on) a third-party (the IdP) to create new users
        oidc_login_disable_registration = true;

        ## If set to true the user will be redirected to the
        ## logout endpoint of the OIDC provider after logout
        ## in Nextcloud. After successful logout the OIDC
        ## provider will redirect back to "oidc_login_logout_url" (MUST be set).
        oidc_login_end_session_redirect = false;

        ## Allow only users in configured value(s) to access Nextcloud. In case the user
        ## is not assigned to this value (read from oidc_login_attributes) the login
        ## will not be allowed for this user.
        ##
        ## Must be specified as an array of values (e.g. roles) that are allowed to
        ## access Nextcloud. e.g. "oidc_login_filter_allowed_values" = array("role1"; "role2")
        oidc_login_filter_allowed_values = null;

        ## Hide the NextCloud password change form.
        oidc_login_hide_password_form = false;

        ## The minimum time in seconds to wait between requests to the jwks_uri endpoint.
        ## Avoids that the provider will be DoSed when someone requests with unknown kids.
        ## The default is 10 seconds.
        oidc_login_min_time_between_jwks_requests = 10;

        ## Enable authentication with user/password for DAV clients that do not
        ## support token authentication (e.g. DAVx⁵)
        oidc_login_password_authentication = true;

        ## URL of provider. All other URLs are auto-discovered from .well-known
        oidc_login_provider_url = "https://authelia.rovacsek.com";

        ## Run in LDAP proxy mode
        ## In this mode; instead of creating users of its own; OIDC login
        ## will get the existing user from an LDAP database and only
        ## perform authentication with OIDC. All user data will be derived
        ## from the LDAP database instead of the OIDC user response
        ##
        ## The `id` attribute in `oidc_login_attributes` must return the
        ## "Internal Username" (see expert settings in LDAP integration)
        oidc_login_proxy_ldap = false;

        ## The time in seconds used to cache public keys from provider.
        ## The default value is 1 day.
        oidc_login_public_key_caching_time = 86400;

        ## Fallback to direct login if login from OIDC fails
        ## Note that no error message will be displayed if enabled
        oidc_login_redir_fallback = false;

        ## Set OpenID Connect scope
        oidc_login_scope = "openid profile email groups nextcloud_userinfo";

        ## For development; you may disable TLS verification. Default value is `true`
        ## which should be kept in production
        oidc_login_tls_verify = true;

        ## If true; nextcloud will download user avatars on login.
        ## This may lead to security issues as the server does not control
        ## which URLs will be requested. Use with care.
        oidc_login_update_avatar = false;

        ## Use external storage instead of a symlink to the home directory
        ## Requires the files_external app to be enabled
        oidc_login_use_external_storage = false;

        ## Use ID Token instead of UserInfo
        oidc_login_use_id_token = false;

        ## Enable use of WebDAV via OIDC bearer token.
        oidc_login_webdav_enabled = false;

        ## The time in seconds used to cache the OIDC well-known configuration from the provider.
        ## The default value is 1 day.
        oidc_login_well_known_caching_time = 86400;

        overwriteprotocol = "https";

        preview_ffmpeg_path = "${pkgs.ffmpeg-full}/bin/ffmpeg";

        "profile.enabled" = false;

        reduce_to_languages = [ "en" ];

        trusted_domains = [ self.common.config.services.nextcloud.ipv4 ];

        trusted_proxies = [ self.common.config.services.nginx.ipv4 ];
      };
    };

    nginx.virtualHosts."nextcloud.rovacsek.com" = {
      enableAuthelia = false;
      forceSSL = true;
      # TODO: remove self signed certificate in the future.
      sslCertificate = "${cert}/share/self-signed.crt";
      sslCertificateKey = "${cert}/share/privkey.key";
    };

    prometheus.exporters = {
      # TODO: implement the below
      # mysqld.enable = true;
      nextcloud = {
        enable = true;
        tokenFile = config.age.secrets.nextcloud-exporter-token.path;
        url = "https://${config.services.nextcloud.hostName}";
      };
      redis.enable = true;
    };

    # The exporter defaults to redis://localhost:6379, but nixpkgs gives
    # NAMED redis instances port = 0 (socket-only), so prometheus-redis-
    # exporter could never connect and logged "Couldn't connect to redis"
    # every 15 s for 30+ days — misread as a dead Redis while Nextcloud
    # (wired to the unix socket by nixpkgs' configureRedis) stayed healthy.
    # Open the loopback TCP listener (bind already defaults to 127.0.0.1,
    # guest-local only); Nextcloud's config.php keeps using the socket, so
    # the app side is untouched. The exporter-side alternative
    # (-redis.addr=unix://…) was rejected: it needs the redis-exporter user
    # in the nextcloud group or loosened socket perms.
    redis.servers.nextcloud.port = 6379;

    redis.servers.nextcloud.settings = {
      maxmemory = "512m";
      maxmemory-policy = "volatile-lfu";
    };
  };

  # If boot or zfs services are utilised, ensure zfs mounts are completed
  # prior to starting nextcloud related services.
  # Note that both nextcloud-cron and nextcloud-update-plugins
  # as well as other services such as nginx exist also as part of
  # nextcloud, however they are either dependent on nextcloud-setup
  # or phpfpm-nextcloud so we do not need to add the after here as it's
  # implied.
  #
  # An unclean shutdown can leave MySQL's transaction cache log (tc.log) in a
  # corrupt state, which stops mysqld from starting. A single oneshot unit
  # removes the stale file from the MySQL data directory (on dragonite this is
  # bind-mounted from /var/lib/mysql-nextcloud via the host's shares); both
  # mysql and the nextcloud services depend on it so the cleanup runs once,
  # before any of them start.
  systemd.services =
    let
      zfsAfter = lib.optionals (zfsBootSupported || zfsServiceSupported) [
        "zfs-mount.service"
      ];
      tcLogCleanup = "mysql-tc-log-cleanup.service";
    in
    {
      mysql-tc-log-cleanup = {
        description = "Remove stale MySQL tc.log to allow startup after an unclean shutdown";
        after = zfsAfter;
        serviceConfig = {
          Type = "oneshot";
          ExecStart = "${pkgs.coreutils}/bin/rm -f ${config.services.mysql.dataDir}/tc.log";
        };
      };

      mysql = {
        after = [ tcLogCleanup ];
        wants = [ tcLogCleanup ];
      };

      nextcloud-setup = {
        after = zfsAfter ++ [ tcLogCleanup ];
        wants = [ tcLogCleanup ];
      };

      phpfpm-nextcloud = {
        after = zfsAfter ++ [ tcLogCleanup ];
        wants = [ tcLogCleanup ];

        # go-vod is spawned by memories from a php-fpm worker, so it runs
        # inside this unit's sandbox. The phpfpm module sets PrivateDevices,
        # which hides the container's bind-mounted NVIDIA devices, so
        # ffmpeg's NVENC init fails (500 on init.m4s, no GPU activity).
        # Open the device gate for this unit; the container's DeviceAllow
        # already permits the devices. LD_LIBRARY_PATH exposes the driver
        # userspace ffmpeg dlopens (same as modules/jellyfin).
        environment.LD_LIBRARY_PATH = "/run/opengl-driver/lib";
        serviceConfig.PrivateDevices = lib.mkForce false;
      };
    };

  users = {
    groups.nextcloud.gid = 10003;
    users.nextcloud.uid = 988;
  };
}
