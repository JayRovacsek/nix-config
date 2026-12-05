{ ... }:
{
  # Extended options for nginx
  imports = [ ../../options/modules/nginx ];

  networking.firewall.allowedTCPPorts = [
    80
    443
  ];

  services = {
    nginx = {
      enable = true;
      enableReload = true;
      recommendedTlsSettings = true;
      recommendedOptimisation = true;
      recommendedGzipSettings = true;
      recommendedProxySettings = true;
      recommendedBrotliSettings = true;

      # Structured JSON access log so Grafana Alloy can parse status, method,
      # uri, user-agent and client IP into Loki labels for the nginx dashboard.
      # `log_format` must live in the http context before it is referenced, so
      # it goes in commonHttpConfig (this nixpkgs nginx module has no
      # appendConfigs option). The statusPage server keeps `access_log off`,
      # so /nginx_status scrapes do not pollute this log.
      commonHttpConfig = ''
        log_format json_combined escape=json '{ "time_local":"$time_local", "remote_addr":"$remote_addr", "remote_user":"$remote_user", "method":"$request_method", "uri":"$uri", "server_name":"$server_name", "status":$status, "body_bytes_sent":$body_bytes_sent, "request_time":$request_time, "http_referer":"$http_referer", "http_user_agent":"$http_user_agent" }';
        access_log /var/log/nginx/access.log json_combined;
      '';
    };

    prometheus.exporters.nginx.enable = true;
  };
}
