{ self, ... }:
{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (config.lib.topology)
    mkInternet
    mkRouter
    mkSwitch
    mkConnection
    ;
  inherit (pkgs.stdenv.hostPlatform) system;
  inherit (lib) recursiveUpdate;

  # Hosts rendered as full nixos nodes. A handful are excluded below; those
  # must also be dropped from the dragonite container nodes, otherwise a
  # container node is created (via dragonite's container list) without a
  # deviceType, since the nixos extractor only supplies one for hosts that
  # remain in this set.
  topologyHosts = builtins.removeAttrs self.nixosConfigurations [
    "amazon"
    "butterfree"
    "ditto"
    "grimer"
    "jynx"
    "linode"
    "mew"
    "oracle"
    "oddish"
    "rpi4"
    "rpi5"
    # Temporarily removed until I can better represent the hosts
    "magikarp"
    "magnemite"
    "magneton"
    "onix"
    "tentacruel"
  ];

  # The nixos-container extractor only sees guests attached via `interfaces`
  # or `macvlans`, but dragonite attaches its containers via `hostBridge`.
  # Connect each guest's eth0 directly to the vlan interface it is bridged
  # onto, so it binds to that network without needing the bridge hop.
  dragoniteContainers = self.nixosConfigurations.dragonite.config.containers or { };

  # Microvm analogue: the adapter's guests carry no `containers`-style
  # projection, but their VLAN membership is an inventory FACT (hosts.<n>.vlan),
  # and the host side already joins each guest's tap onto br-<vlan>. Project
  # the same eth0->vlan connection for them so a microvm guest reads on the
  # graph exactly like a container guest; VLAN-less guests render unconnected
  # (the adapter's documented "no automatic attachment" honesty rule).
  dragoniteMicrovms = builtins.attrNames (
    self.nixosConfigurations.dragonite.config.microvm.vms or { }
  );

  dragoniteMicrovmNodes = lib.filterAttrs (name: _: lib.hasAttr name topologyHosts) (
    lib.listToAttrs (
      map (n: {
        name = n;
        value = {
          deviceType = "nixos";
          interfaces.eth0.physicalConnections = lib.optionals (
            (self.common.config.hosts.${n}.vlan or null) != null
          ) [ (mkConnection "dragonite" self.common.config.hosts.${n}.vlan) ];
        };
      }) dragoniteMicrovms
    )
  );

  dragoniteVlans = lib.unique (
    (lib.mapAttrsToList (_: c: lib.removePrefix "br-" c.hostBridge) dragoniteContainers)
    ++ lib.filter (v: v != null) (map (n: self.common.config.hosts.${n}.vlan or null) dragoniteMicrovms)
  );

  dragoniteContainerNodes = lib.filterAttrs (name: _: lib.hasAttr name topologyHosts) (
    lib.mapAttrs (_: c: {
      deviceType = "nixos";
      interfaces.eth0.physicalConnections = [
        (mkConnection "dragonite" (lib.removePrefix "br-" c.hostBridge))
      ];
    }) dragoniteContainers
  );
in
{
  nixosConfigurations = topologyHosts;

  nodes = {
    # WAN interfaces
    internet = mkInternet { connections = mkConnection "pfsense" "em0"; };
    openvpn1 = mkInternet { connections = mkConnection "pfsense" "ovpnc1"; };
    openvpn2 = mkInternet { connections = mkConnection "diglett" "eth0"; };

    # Simple bindings of interface -> network for most hosts
    # These seem like they'd be for free _if_ I were using
    # networking.interface options, but I'm explicitly using
    # systemd-networkd rules. TODO: See if I can get the below
    # for free :)
    alakazam.interfaces.eth0.network = "lan";
    cloyster = {
      deviceType = "nixos";
      interfaces.wlan0.network = "wlan";
    };
    diglett = {
      interfaces = {
        eth0 = { };
        tun0.network = "ovpnc2";
      };
    };
    dragonite.interfaces = lib.mkForce (
      let
        interfaces = builtins.foldl' (
          acc: vlan:
          recursiveUpdate acc {
            ${vlan} = {
              network = vlan;
              virtual = true;
            };
          }
        ) { } dragoniteVlans;
      in
      recursiveUpdate { eth0.network = "lan"; } interfaces
    );

    gastly.interfaces.wlan0.network = "wlan";
    ivysaur.interfaces.eth0.network = "lan";
    jigglypuff.interfaces.vlan-dns.network = "dns";
    jynx = {
      deviceType = "nixos";
      interfaces.wlan0.network = "wlan";
    };
    wartortle.interfaces.eth0.network = "lan";
    wigglytuff.interfaces.wlan0.network = "iot";
    zubat.interfaces.eth0.network = "lan";

    pfsense = mkRouter "pfsense" {
      info = "pfsense";
      image = "${self.packages.${system}.pfsense-logo}/share/logo.png";
      interfaceGroups = [
        [ "em0" ]
        [ "em1" ]
        [ "ovpnc1" ]
        [ "ovpnc2" ]
      ];

      interfaces =
        let
          interfaces = builtins.foldl' (
            acc: vlan:
            recursiveUpdate acc {
              ${vlan.name} = {
                network = vlan.name;
                addresses = [ "192.168.${builtins.toString vlan.vlan-tag}.1" ];
                virtual = true;
              };
            }
          ) { } self.common.config.networks;
        in
        {
          em0 = { };
          em1 = {
            addresses = [ "192.168.1.1" ];
            network = "lan";
          };
          ovpnc1 = { };
          ovpnc2 = {
            physicalConnections = [ (mkConnection "diglett" "tun0") ];
          };
        }
        // interfaces;
    };

    switch = mkSwitch "US-24" {
      info = "Ubiquiti UniFi 24 Port Managed Switch with SFP";
      image = "${self.packages.${system}.ubiquiti-logo}/share/logo.png";
      interfaceGroups = [
        [
          "eth0"
          "eth1"
          "eth2"
          "eth4"
        ]
        [ "eth3" ]
      ];
      interfaces =
        let
          interfaces = builtins.foldl' (
            acc: vlan:
            recursiveUpdate acc {
              ${vlan.name} = {
                network = vlan.name;
                virtual = true;
                physicalConnections = [
                  (mkConnection "pfsense" vlan.name)
                ]
                ++ lib.optionals (builtins.elem vlan.name dragoniteVlans) [
                  (mkConnection "dragonite" vlan.name)
                ];
                sharesNetworkWith = [ ];
              };
            }
          ) { } self.common.config.networks;
        in
        recursiveUpdate {
          eth0 = {
            network = "lan";
            physicalConnections = [ (mkConnection "pfsense" "em1") ];
          };
          eth1 = {
            network = "lan";
            physicalConnections = [
              (mkConnection "alakazam" "eth0")
              (mkConnection "ivysaur" "eth0")
              (mkConnection "wartortle" "eth0")
              (mkConnection "zubat" "eth0")
            ];
          };
          eth2 = {
            network = "lan";
            physicalConnections = [ (mkConnection "dragonite" "eth0") ];
          };
          eth3 = {
            network = "dns";
            physicalConnections = [ (mkConnection "jigglypuff" "vlan-dns") ];
          };
          eth4 = {
            network = "lan";
            physicalConnections = [ (mkConnection "wap" "eth0") ];
          };
        } interfaces;
    };

    wap = mkSwitch "AP AC Lite" {
      hardware.info = "Ubiquiti UniFi AP AC Lite 802.11ac Access Point";
      image = "${self.packages.${system}.ubiquiti-logo}/share/logo.png";
      interfaceGroups = [
        [ "eth0" ]
        [ "wlan1" ]
        [ "wlan2" ]
      ];
      interfaces = {
        eth0 = { };
        wlan1 = {
          network = "wlan";
          physicalConnections = [
            (mkConnection "cloyster" "wlan0")
            (mkConnection "gastly" "wlan0")
          ];
        };
        wlan2 = {
          network = "iot";
          physicalConnections = [ (mkConnection "wigglytuff" "wlan0") ];
        };
      };
    };
  }
  // dragoniteContainerNodes
  // dragoniteMicrovmNodes;

  networks =
    let
      networks = builtins.foldl' (
        acc: vlan:
        recursiveUpdate acc {
          ${vlan.name} = {
            inherit (vlan) name;
            cidrv4 = "192.168.${builtins.toString vlan.vlan-tag}.0/24";
          };
        }
      ) { } self.common.config.networks;
    in
    recursiveUpdate {
      lan = {
        name = "lan";
        cidrv4 = "192.168.1.0/24";
      };
      ovpnc2 = {
        name = "ovpnc2";
      };
    } networks;
}
