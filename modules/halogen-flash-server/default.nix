{ self, pkgs, ... }:
{
  imports = [ ../../options/modules/halogen-flash-server ];

  networking.firewall.allowedTCPPorts = [ 11435 ];

  services.halogen-flash-server = {
    enable = true;
    enableVision = false;
    hostAddress = "0.0.0.0";
    # Run the nix-built package directly instead of the upstream OCI image.
    runtime = "package";
    applyRecommendedSystemSettings = true;
    checkpointFile = "qwen4-35b-a3b-ht4.hgn";
    modelDir = "/srv/halogen-models/qwen4";
    modelRepo = "peonist-ai/halogen-qwen4-35b-a3b-ht4";
    visionFile = "qwen4-35b-a3b-vision.hgn";
    lookupTableFile = "qwen4-35b-a3b-ht4-ngram.hgn";
    npu = {
      enable = true;
      models = [ "d3-nano" ];
      xrtPackage = self.packages.${pkgs.stdenv.hostPlatform.system}.xrt-amdxdna;
    };
  };
}
