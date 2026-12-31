{ self }:
let
  inherit (self.common.overlays) darwin linux system-agnostic;
  inherit (self.inputs)
    agenix
    nur
    ;
in
{
  all = system-agnostic ++ darwin ++ linux;

  darwin = [
    self.overlays.dockutil-bin
    self.overlays.keepassxc
  ];

  linux = [
    self.overlays.aggregateModules
    self.overlays.handbrake
    self.overlays.onnxruntime
    self.overlays.opencv
  ];

  system-agnostic = [
    agenix.overlays.default
    nur.overlays.default
  ];
}
