{ self, ... }:
let
  inherit (self.common.config.services) bedrock-connect minecraft;
in
{
  imports = [
    ../../options/modules/bedrock-connect
  ];

  services.blocky.settings.customDNS.mapping = {
    "geo.hivebedrock.network" = minecraft.ipv4;
    "hivebedrock.network" = minecraft.ipv4;
    "play.inpvp.net" = minecraft.ipv4;
    "mco.lbsg.net" = minecraft.ipv4;
    "play.galaxite.net" = minecraft.ipv4;
    "play.enchanted.gg" = minecraft.ipv4;
  };

  # The firewall is owned by the options module via openFirewall; do not
  # duplicate rules here. The shared inventory port feeds both the bedrock
  # listener and the ICE side (webrtcPort locks to it by default).
  services.bedrock-connect = {
    enable = true;
    inherit (bedrock-connect) port;
    servers = [
      {
        name = "Home Server";
        iconUrl = "https://i.imgur.com/nhumQVP.png";
        address = minecraft.ipv4;
        port = minecraft.bedrock-port;
      }
    ];
  };
}
