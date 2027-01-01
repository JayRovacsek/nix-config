{
  config,
  lib,
  self,
  ...
}:
let
  inherit (self.lib) merge;
  inherit (self.lib.nginx)
    generate-domains
    generate-vhosts
    ;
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

  # NOTE: client-facing forwarding headers (Host, X-Real-IP, X-Forwarded-*)
  # are deliberately NOT declared per-location below. The fleet nginx module
  # sets recommendedProxySettings = true, so nixpkgs injects its recommended
  # forwarding-header include into every proxied location. Hand-declaring
  # the same header names duplicated them in the rendered config, and Go
  # HTTP front-ends (Anubis, Authelia) reject a second Host header with
  # HTTP 400 "too many host headers" — observed fleet-wide in production,
  # Dec 2026. Let the module own the defaults instead.

  # Single Anubis instance on natu fronts every gated service (December 2026
  # topology: web -> anubis -> dispatcher -> authelia-scoped app). Carve-out
  # locations are declared per service below and deliberately untouched: they
  # carry their own API-key authentication (or hard client constraints, e.g.
  # nextcloud's DAV/sync routes) and must never incur a proof-of-work cost.
  anubis-target = "${anubis.protocol}://${anubis.ipv4}:${builtins.toString anubis.port}";

  # Nidorina's own r-proxy fabric identity — the dispatcher listener binds
  # strictly here (never 0.0.0.0), and the single Anubis instance targets it.
  nginxFabric = self.common.config.services.nginx;

  # Services opted into the anubis chain via the inventory boolean.
  gatedServices = lib.filterAttrs (_: v: v.anubisGate or false) self.common.config.services;

  # App-facing tuning applied on the FINAL proxy hop for services needing more
  # than defaults. Shared between nextcloud's public carve-outs (direct-to-app
  # clients that never reach Anubis) and its dispatcher leg. The forwarding
  # headers intentionally absent: the module's recommended include owns them.
  #
  # Large-media tuning (January 2027 audit): multi-gigabyte InstantUpload
  # videos over mobile uplinks occupy the connection for minutes (observed
  # p90 ~291 s, max ~532 s on 201s; the 408/400/499 failure storm snapped
  # transfers against nginx's 60 s default timers). Stream the request body
  # instead of spooling it to disk on this hop, give the transfer room to
  # breathe, and match the app's maxUploadSize (20G) so front-door and
  # backend caps agree.
  nextcloud-app-extra = ''
    index index.php index.html /index.php$request_uri;

    proxy_buffering off;
    proxy_request_buffering off;
    client_body_timeout 600s;
    proxy_connect_timeout 75s;
    proxy_send_timeout 600s;
    proxy_read_timeout 600s;
    send_timeout 600s;
    proxy_hide_header Referrer-Policy;
    proxy_hide_header X-Content-Type-Options;
    proxy_hide_header X-Frame-Options;
    proxy_hide_header X-XSS-Protection;

    client_max_body_size 20G;
    fastcgi_buffers 64 4K;
    fastcgi_hide_header X-Powered-By;
    gzip on;
    gzip_vary on;
    gzip_comp_level 4;
    gzip_min_length 256;
    gzip_proxied expired no-cache no-store private no_last_modified no_etag auth;
    gzip_types application/atom+xml application/javascript application/json application/ld+json application/manifest+json application/rss+xml application/vnd.geo+json application/vnd.ms-fontobject application/x-font-ttf application/x-web-app-manifest+json application/xhtml+xml application/xml font/opentype image/bmp image/svg+xml image/x-icon text/cache-manifest text/css text/plain text/vcard text/vnd.rim.location.xloc text/vtt text/x-component text/x-cross-domain-policy;
  '';

  # Per-service extra directives for the dispatcher legs. Only grafana needs
  # the WebSocket pairing (wss://grafana.*/api/live/ws must survive the final
  # hop); nextcloud reuses the shared app-facing block. Everything else takes
  # the module defaults.
  dispatcher-extra = {
    grafana = ''
      proxy_http_version 1.1;
      proxy_set_header Upgrade $http_upgrade;
      proxy_set_header Connection $connection_upgrade;
    '';
    nextcloud = nextcloud-app-extra;
  };

  # Internal post-challenge dispatcher: one virtual host per gated service,
  # listening ONLY on nidorina's fabric address at anubis.dispatcherPort.
  # Anubis hairpins every PoW-passed request here with the original Host
  # intact, and these servers apply the inventory's authelia scope: services
  # with authelia = true gain the injected /authelia subrequest leg (the same
  # enableAuthelia machinery the public vhosts carried before the flip),
  # while authelia = false services (seerr, nextcloud) proxy straight
  # through. Public-layer carve-outs never reach this listener.
  #
  # Keys are namespaced (dispatcher-*) because the dispatcher's serverNames
  # deliberately duplicate the public FQDNs — nginx routes by listen+Host,
  # the attrset keys only need to stay unique within services.nginx.
  #
  # Host-fidelity caveat: dispatch keys on the Host header Anubis forwards.
  # Transparent passthrough is Anubis's documented behaviour for the pinned
  # release, but it could not be exercised offline; the catch-all server
  # below turns any mismatch into a loud 403 rather than a silent misroute.
  # Verify on first deploy: each gated service's access log must show its own
  # server_name on real traffic.
  dispatcher-vhosts = lib.listToAttrs (
    lib.concatLists (
      lib.mapAttrsToList (
        serviceName: service:
        map
          (
            domain:
            let
              extra =
                if builtins.hasAttr serviceName dispatcher-extra then dispatcher-extra.${serviceName} else "";
            in
            {
              name = "dispatcher-${serviceName}.${domain}";
              value = {
                enableAuthelia = service.authelia or false;
                forceSSL = false;
                listen = [
                  {
                    addr = nginxFabric.ipv4;
                    port = anubis.dispatcherPort;
                  }
                ];
                locations."/" = {
                  extraConfig = extra;
                  proxyPass = "${service.protocol}://${service.ipv4}:${builtins.toString service.port}";
                };
                serverName = domain;
              };
            }
          )
          (generate-domains {
            inherit config;
            inherit (service) subdomain;
          })
      ) gatedServices
    )
  );

  # Loud failure instead of silent misrouting for anything landing on the
  # dispatcher listener without a matching Host (see the caveat above).
  dispatcher-catch-all = {
    "_" = {
      default = true;
      enableAuthelia = false;
      forceSSL = false;
      listen = [
        {
          addr = nginxFabric.ipv4;
          port = anubis.dispatcherPort;
        }
      ];
      locations."/" = {
        return = 403;
      };
      serverName = "_";
    };
  };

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
    # Public surface for the oddish guest; base leg routes via natu's single
    # Anubis instance, which hairpins to the internal dispatcher where the
    # authelia scope is applied (December 2026 topology flip).
    overrides = {
      enableAuthelia = false;
      locations =
        let
          app-proxy-pass = "${bazarr.protocol}://${bazarr.ipv4}:${builtins.toString bazarr.port}";
        in
        {
          "/" = {
            proxyPass = anubis-target;
          };
          "~ ^(/bazarr)?/api" = {
            extraConfig = "";
            proxyPass = app-proxy-pass;
          };
        };
    };
  };

  deluge-vhost = generate-vhosts {
    inherit config;
    inherit (deluge) subdomain;
    overrides = {
      enableAuthelia = false;
      locations."/" = {
        proxyPass = anubis-target;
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
      # Auth moved to the internal dispatcher (December 2026 topology flip):
      # the public leg now rides Anubis first, SSO second.
      enableAuthelia = false;
      locations = {
        "/" = {
          # WebSocket passthrough rationale unchanged (nginx proxies upstream
          # as HTTP/1.0 by default, which cannot carry the 101
          # Switching-Protocols handshake, so pin 1.1 and forward the
          # upgrade headers; the $connection_upgrade map is emitted
          # unconditionally by the nixpkgs nginx module — without this,
          # wss://grafana.*/api/live/ws is refused; harmonia-vhost below
          # uses the same pairing). Forwarding headers ride on the module's
          # recommendedProxySettings include — see the note at the top.
          extraConfig = ''
            proxy_http_version 1.1;
            proxy_set_header Upgrade $http_upgrade;
            proxy_set_header Connection $connection_upgrade;
          '';
          proxyPass = anubis-target;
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
        # The template's hand-written Host / X-Forwarded-For declarations are
        # deliberately dropped as redundant with the module's recommended
        # proxy header include (see the note at the top); every other
        # directive is kept verbatim.
        extraConfig = ''
          proxy_connect_timeout 300;
          proxy_redirect http:// https://;
          proxy_http_version 1.1;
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
          # Simplified to the module's recommended forwarding headers (see
          # the note at the top). The former hand-pinned strict
          # X-Forwarded-For was moot anyway: the module include is emitted
          # after extraConfig and already won on name collisions.
          proxyPass = anubis-target;
        };
      };
    };
  };

  lidarr-vhost = generate-vhosts {
    inherit config;
    inherit (lidarr) subdomain;
    overrides = {
      enableAuthelia = false;
      locations =
        let
          api-proxy-pass = "${lidarr.protocol}://${lidarr.ipv4}:${builtins.toString lidarr.port}";
        in
        {
          "/" = {
            proxyPass = anubis-target;
          };
          # API-key plane stays direct-to-app (unchanged semantics).
          "~ ^(/lidarr)?/api" = {
            extraConfig = "";
            proxyPass = api-proxy-pass;
          };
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

      locations =
        let
          app-proxy-pass = "${nextcloud.protocol}://${nextcloud.ipv4}:${builtins.toString nextcloud.port}";
        in
        {
          # Browser-facing routes ride the anubis chain (web -> anubis ->
          # app; nextcloud stays out of authelia's scope per the inventory).
          # The public hop only needs the upload-path essentials — large
          # WebDAV uploads must clear nginx's 1 MiB default BEFORE reaching
          # Anubis — while the app-facing tuning lives in nextcloud-app-extra
          # on the dispatcher leg and the carve-outs below. The dual-reverse-
          # proxy rationale (copy of the recommended nextcloud proxy config,
          # minus any headers) is preserved upstream in that binding.
          "/" = {
            extraConfig = ''
              proxy_buffering off;
              client_max_body_size 20G;
            '';
            proxyPass = anubis-target;
          };
          # Client/API carve-outs (owner ruling, December 2026): sync and
          # DAV clients cannot solve a proof-of-work challenge, so these
          # stay direct-to-app with the full app-facing tuning. Anchored
          # regexes keep gixy's unanchored_regex check quiet.
          "~ ^(/nextcloud)?/status.php" = {
            extraConfig = nextcloud-app-extra;
            proxyPass = app-proxy-pass;
          };
          "~ ^(/nextcloud)?/remote.php/(dav|webdav)" = {
            extraConfig = nextcloud-app-extra;
            proxyPass = app-proxy-pass;
          };
          # Native-client control plane (December 2026 follow-up): the
          # Android/desktop clients negotiate over OCS, keepalive (204) and
          # thumb endpoints that sit OUTSIDE the DAV carve-outs above. The
          # natu anubis journal (48 h audit, 2026-12-31) showed weight-10
          # challenges issued for exactly those paths to Nextcloud-android
          # and mirall user agents — unsolvable by any native client, so
          # auto-upload died before DAV transfer even began. These endpoints
          # carry Nextcloud's own session/auth, so they join the carve-out
          # doctrine stated above: no proof-of-work cost.
          "~ ^(/nextcloud)?/(ocs/|index.php/(204|avatar/|core/preview))" = {
            extraConfig = nextcloud-app-extra;
            proxyPass = app-proxy-pass;
          };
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
    overrides = {
      enableAuthelia = false;
      locations =
        let
          direct-proxy-pass = "${prowlarr.protocol}://${prowlarr.ipv4}:${builtins.toString prowlarr.port}";
        in
        {
          "/" = {
            proxyPass = anubis-target;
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
  };

  radarr-vhost = generate-vhosts {
    inherit config;
    inherit (radarr) subdomain;
    overrides = {
      enableAuthelia = false;
      locations =
        let
          api-proxy-pass = "${radarr.protocol}://${radarr.ipv4}:${builtins.toString radarr.port}";
        in
        {
          "/" = {
            proxyPass = anubis-target;
          };
          # API-key plane stays direct-to-app (unchanged semantics).
          "~ ^(/radarr)?/api" = {
            extraConfig = "";
            proxyPass = api-proxy-pass;
          };
        };
    };
  };

  sonarr-vhost = generate-vhosts {
    inherit config;
    inherit (sonarr) subdomain;
    overrides = {
      enableAuthelia = false;
      locations =
        let
          api-proxy-pass = "${sonarr.protocol}://${sonarr.ipv4}:${builtins.toString sonarr.port}";
        in
        {
          "/" = {
            proxyPass = anubis-target;
          };
          # API-key plane stays direct-to-app (unchanged semantics).
          "~ ^(/sonarr)?/api" = {
            extraConfig = "";
            proxyPass = api-proxy-pass;
          };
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

    # The pinned nixpkgs enables the gixy gate by default (checkConfig.enable)
    # with four baseline skips. An explicit `skips` assignment here REPLACES
    # that declared default rather than appending to it, so the four baselines
    # are restated alongside the single addition below.
    #
    # proxy_set_header_redefinition is suppressed for the dispatcher virtual
    # hosts standing behind Anubis: each authelia-scoped dispatcher server
    # declares an internal `location /authelia` (the auth_request subrequest
    # endpoint) that sets its own proxy_set_header block, so nginx
    # inheritance drops the http-scope recommended forwarding headers (Host,
    # X-Real-IP, X-Forwarded-Server) there and gixy flags it. The obvious fix
    # — re-declaring those headers inside /authelia — makes the auth subrequest
    # carry a duplicate Host header, which Authelia rejects with HTTP 400 "too
    # many host headers", breaking SSO fleet-wide (observed in production,
    # Dec 2026). The internal /authelia endpoint does not consume the dropped
    # client-facing headers, so this is a false positive for the auth_request
    # idiom and is suppressed rather than "fixed".
    checkConfig = {
      enable = true;
      skips = [
        "default_server_flag"
        "try_files_is_evil_too"
        "proxy_buffering_off"
        "ssl_ecdh_curve"
        "proxy_set_header_redefinition"
      ];
    };

    appendHttpConfig = ''
      proxy_headers_hash_max_size 1024;
      proxy_headers_hash_bucket_size 128;
    '';

    virtualHosts = merge (
      [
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
      ]
      ++ [
        dispatcher-catch-all
        dispatcher-vhosts
      ]
    );
  };
}
