{
  self,
  ...
}:
{
  imports = with self.nixosModules; [
    agenix
    container-guest
    minimax-h3
    time
    timesyncd
  ];

  networking.hostName = "smeargle";

  system.stateVersion = "26.05";

  services.minimax-h3 = {
    host = self.common.config.services.minimax-h3.ipv4;
    allowExternalBindAck = true;
  };
}
