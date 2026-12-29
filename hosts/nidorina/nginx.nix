{
  config,
  lib,
  self,
  ...
}:
let
  inherit (self.lib) merge;
  inherit (self.lib.nginx) generate-vhosts;
  inherit (self.common.config.services)
    anubis
    authelia
    bazarr
    deluge
    firefox-syncserver
    grafana
    harmonia
    jellyfin
    lidarr
    nextcloud
    pfsense
    prowlarr
    radarr
    seerr
    sonarr
    unifi
    ;

  # Forwarding headers Anubis needs to weigh incoming requests correctly
  # (upstream nginx integration snippet + historical 9ac0f9bd glue). Applied
  # to the browser-facing base location of every gated service only.
  anubis-forwarding-headers = ''
    proxy_set_header Host $host;
    proxy_set_header X-Real-IP $remote_addr;
    proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
    proxy_set_header X-Forwarded-Proto $scheme;
  '';

  # Resolve a gated service name to its dedicated Anubis instance address on
  # natu. Carve-out locations (API endpoints, websockets, download handlers)
  # are declared per service below and deliberately untouched: they carry
  # their own API-key authentication and must never incur a proof-of-work
  # cost.
  anubis-gate-target =
    serviceName:
    let
      gate = self.common.config.services.${serviceName}.anubisGate;
    in
    "${anubis.protocol}://${anubis.ipv4}:${builtins.toString gate.port}";

  authelia-vhost = generate-vhosts {
    inherit config;
    inherit (authelia) subdomain;
    overrides = {
      default = true;
      locations =
        let
          proxyPass = "${authelia.protocol}://${authelia.ipv4}:${builtins.toString authelia.port}";
        in
        {
          "/" = {
            inherit proxyPass;
          };
          # Widened from "/api/verify" to the whole auth-control plane to
          # match the linuxserver reverse-proxy-confs template (2025/07/18)
          # and the anchored carve-out convention used by the arr family
          # below. Anchored so gixy's unanchored_regex check stays quiet.
          "~ ^(/authelia)?/api" = {
            inherit proxyPass;
          };
        };
    };
  };

  bazarr-vhost = generate-vhosts {
    inherit config;
    inherit (bazarr) subdomain;
    # Public surface for the oddish guest; base leg routes via natu's
    # Anubis instance (authelia gates it as with the rest of the suite).
    overrides.locations =
      let
        app-proxy-pass = "${bazarr.protocol}://${bazarr.ipv4}:${builtins.toString bazarr.port}";
      in
      {
        "/" = {
          extraConfig = anubis-forwarding-headers;
          proxyPass = anubis-gate-target "bazarr";
        };
        "~ ^(/bazarr)?/api" = {
          extraConfig = "";
          proxyPass = app-proxy-pass;
        };
      };
  };

  deluge-vhost = generate-vhosts {
    inherit config;
    inherit (deluge) subdomain;
    overrides.locations = {
      "/" = {
        extraConfig = anubis-forwarding-headers;
        proxyPass = anubis-gate-target "deluge";
      };
    };
  };

  firefox-syncserver-vhost = generate-vhosts {
    inherit config;
    inherit (firefox-syncserver) subdomain;
    overrides = {
      enableAuthelia = false;
      locations."/".proxyPass =
        "${firefox-syncserver.protocol}://${firefox-syncserver.ipv4}:${builtins.toString firefox-syncserver.port}";
    };
  };

  grafana-vhost = generate-vhosts {
    inherit config;
    inherit (grafana) subdomain;
    overrides = {
      locations = {
        "/" = {
          # Anubis weighing headers first; then the original WebSocket
          # passthrough rationale holds unchanged (nginx proxies upstream as
          # HTTP/1.0 by default, which cannot carry the 101
          # Switching-Protocols handshake, so pin 1.1 and forward the
          # upgrade headers; the $connection_upgrade map is emitted
          # unconditionally by the nixpkgs nginx module — without this,
          # wss://grafana.*/api/live/ws is refused; harmonia-vhost below
          # uses the same pairing).
          extraConfig = anubis-forwarding-headers + ''

            proxy_http_version 1.1;
            proxy_set_header Upgrade $http_upgrade;
            proxy_set_header Connection $connection_upgrade;
          '';
          proxyPass = anubis-gate-target "grafana";
        };
      };
    };
  };

  harmonia-vhost = generate-vhosts {
    inherit config;
    inherit (harmonia) subdomain;
    overrides = {
      enableAuthelia = false;
      locations."/" = {
        # Ref; https://github.com/nix-community/harmonia/?tab=readme-ov-file#configuration-for-public-binary-cache-on-nixos
        extraConfig = ''
          proxy_connect_timeout 300;
          proxy_set_header Host $host;
          proxy_redirect http:// https://;
          proxy_http_version 1.1;
          proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
          proxy_set_header Upgrade $http_upgrade;
          proxy_set_header Connection $connection_upgrade;

          allow 10.0.0.0/8;
          allow 172.16.0.0/12;
          allow 192.168.0.0/16;
          deny all;
        '';
        proxyPass = "${harmonia.protocol}://${harmonia.ipv4}:${builtins.toString harmonia.port}";
      };
    };
  };

  jellyfin-vhost = generate-vhosts {
    inherit config;
    inherit (jellyfin) subdomain;
    overrides = {
      enableAuthelia = false;
      locations =
        let
          proxyPass = "${jellyfin.protocol}://${jellyfin.ipv4}:${builtins.toString jellyfin.port}";
        in
        {
          "/" = {
            extraConfig = "";
            inherit proxyPass;
          };
          "~ ^(/jellyfin)?/socket" = {
            extraConfig = "";
            inherit proxyPass;
            proxyWebsockets = true;
          };
        };
    };
  };

  jellyseerr-vhost = generate-vhosts {
    inherit config;
    inherit (seerr) port subdomain;
    overrides = {
      # Authelia still stands down here (owner ruling): Seerr keeps its own
      # internal sign-in, but the Anubis challenge now taxes unauthenticated
      # scrapers at the door before they ever reach it.
      enableAuthelia = false;
      locations = {
        "/" = {
          # Stricter than the shared helper on this auth-less tier: pinning
          # X-Forwarded-For to the immediate peer stops unauthenticated
          # visitors seeding forged prefixes into Anubis' per-IP weighting.
          extraConfig = ''
            proxy_set_header Host $host;
            proxy_set_header X-Real-IP $remote_addr;
            proxy_set_header X-Forwarded-For $remote_addr;
            proxy_set_header X-Forwarded-Proto $scheme;
          '';
          proxyPass = anubis-gate-target "seerr";
        };
      };
    };
  };

  lidarr-vhost = generate-vhosts {
    inherit config;
    inherit (lidarr) subdomain;
    overrides.locations =
      let
        api-proxy-pass = "${lidarr.protocol}://${lidarr.ipv4}:${builtins.toString lidarr.port}";
      in
      {
        "/" = {
          extraConfig = anubis-forwarding-headers;
          proxyPass = anubis-gate-target "lidarr";
        };
        # API-key plane stays direct-to-app (unchanged semantics).
        "~ ^(/lidarr)?/api" = {
          extraConfig = "";
          proxyPass = api-proxy-pass;
        };
      };
  };

  localhost-vhost = {
    localhost = {
      enableAuthelia = false;
      forceSSL = false;
      locations."/" = {
        extraConfig = ''
          allow 127.0.0.1;
          deny all;
        '';
        proxyPass = "https://127.0.0.1/nginx_status/";
      };
    };
  };

  nextcloud-vhost = generate-vhosts {
    inherit config;
    service-name = "nextcloud";
    inherit (nextcloud) subdomain;
    overrides = {
      enableAuthelia = false;

      useACMEHost = "rovacsek.com";

      kTLS = true;

      locations."/" = {
        proxyPass = "${nextcloud.protocol}://${nextcloud.ipv4}:${builtins.toString nextcloud.port}";
        # The below is required as by default nginx will utilise differing
        # max client body sizes - this is simply a copy of the recommended
        # nextcloud proxy config, minus any headers as the response from
        # the second nginx proxy will add these headers
        #
        # Why do we need a dual reverse proxy config, to avoid needing to rewrite large
        # elements of the upstream opinions on nextcloud.
        extraConfig = ''
          index index.php index.html /index.php$request_uri;

          proxy_buffering off;
          proxy_hide_header Referrer-Policy;
          proxy_hide_header X-Content-Type-Options;
          proxy_hide_header X-Frame-Options;
          proxy_hide_header X-XSS-Protection;
          proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
          proxy_set_header X-Real-IP $remote_addr;

          client_max_body_size 10G;
          fastcgi_buffers 64 4K;
          fastcgi_hide_header X-Powered-By;
          gzip on;
          gzip_vary on;
          gzip_comp_level 4;
          gzip_min_length 256;
          gzip_proxied expired no-cache no-store private no_last_modified no_etag auth;
          gzip_types application/atom+xml application/javascript application/json application/ld+json application/manifest+json application/rss+xml application/vnd.geo+json application/vnd.ms-fontobject application/x-font-ttf application/x-web-app-manifest+json application/xhtml+xml application/xml font/opentype image/bmp image/svg+xml image/x-icon text/cache-manifest text/css text/plain text/vcard text/vnd.rim.location.xloc text/vtt text/x-component text/x-cross-domain-policy;
        '';
      };
    };
  };

  pfsense-vhost = generate-vhosts {
    inherit config;
    inherit (pfsense) subdomain;
    overrides.locations."/".proxyPass =
      "${pfsense.protocol}://${pfsense.ipv4}:${builtins.toString pfsense.port}";
  };

  prowlarr-vhost = generate-vhosts {
    inherit config;
    inherit (prowlarr) subdomain;
    overrides.locations =
      let
        direct-proxy-pass = "${prowlarr.protocol}://${prowlarr.ipv4}:${builtins.toString prowlarr.port}";
      in
      {
        "/" = {
          extraConfig = anubis-forwarding-headers;
          proxyPass = anubis-gate-target "prowlarr";
        };
        # API/download planes carry their own key auth: direct-to-app.
        "~ ^(/prowlarr)?(/[0-9]+)?/api" = {
          extraConfig = "";
          proxyPass = direct-proxy-pass;
        };
        "~ ^(/prowlarr)?(/[0-9]+)?/download" = {
          extraConfig = "";
          proxyPass = direct-proxy-pass;
        };
      };
  };

  radarr-vhost = generate-vhosts {
    inherit config;
    inherit (radarr) subdomain;
    overrides.locations =
      let
        api-proxy-pass = "${radarr.protocol}://${radarr.ipv4}:${builtins.toString radarr.port}";
      in
      {
        "/" = {
          extraConfig = anubis-forwarding-headers;
          proxyPass = anubis-gate-target "radarr";
        };
        # API-key plane stays direct-to-app (unchanged semantics).
        "~ ^(/radarr)?/api" = {
          extraConfig = "";
          proxyPass = api-proxy-pass;
        };
      };
  };

  sonarr-vhost = generate-vhosts {
    inherit config;
    inherit (sonarr) subdomain;
    overrides.locations =
      let
        api-proxy-pass = "${sonarr.protocol}://${sonarr.ipv4}:${builtins.toString sonarr.port}";
      in
      {
        "/" = {
          extraConfig = anubis-forwarding-headers;
          proxyPass = anubis-gate-target "sonarr";
        };
        # API-key plane stays direct-to-app (unchanged semantics).
        "~ ^(/sonarr)?/api" = {
          extraConfig = "";
          proxyPass = api-proxy-pass;
        };
      };
  };

  unifi-vhost = generate-vhosts {
    inherit config;
    inherit (unifi) subdomain;
    overrides.locations."/" = {
      # Unifi Console polls in near-real-time; buffered responses stall it.
      # Mirrors the linuxserver reverse-proxy-confs unifi-controller template
      # (proxy_buffering off on the controller location). Issued via
      # extraConfig because this nixpkgs pin exposes no proxyBuffering
      # location option; covered by the module's built-in proxy_buffering_off
      # gixy skip.
      extraConfig = ''
        proxy_buffering off;
      '';
      proxyPass = "${unifi.protocol}://${unifi.ipv4}:${builtins.toString unifi.port}";
    };
  };
in
{
  services.nginx = {
    domains = [ "rovacsek.com" ];

    resolver = {
      addresses =
        (lib.optionals config.services.blocky.enable [
          "127.0.0.1:${builtins.toString config.services.blocky.settings.ports.dns}"
        ])
        ++ (builtins.map (
          n: "${n}:${builtins.toString self.common.config.services.blocky.port}"
        ) self.common.config.services.blocky.nodes);

      ipv4 = true;
      ipv6 = false;
    };

    statusPage = true;

    appendHttpConfig = ''
      proxy_headers_hash_max_size 1024;
      proxy_headers_hash_bucket_size 128;
    '';

    virtualHosts = merge [
      authelia-vhost
      bazarr-vhost
      deluge-vhost
      firefox-syncserver-vhost
      grafana-vhost
      harmonia-vhost
      jellyfin-vhost
      jellyseerr-vhost
      lidarr-vhost
      localhost-vhost
      nextcloud-vhost
      pfsense-vhost
      prowlarr-vhost
      radarr-vhost
      sonarr-vhost
      unifi-vhost
    ];
  };
}
