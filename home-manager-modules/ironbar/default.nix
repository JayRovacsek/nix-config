# https://github.com/JakeStanger/ironbar/wiki/configuration-guide
{ pkgs, self, ... }:
let
  inherit (pkgs.stdenv.hostPlatform) system;
  inherit (self.common.colour-schemes.tomorrow-night-blue-base16)
    base00
    base01
    base03
    base05
    base08
    ;
in
{
  imports = [ self.inputs.ironbar.homeManagerModules.default ];

  programs.ironbar = {
    enable = true;
    systemd = true;
    config = {
      position = "top";
      height = 32;
      start = [
        {
          type = "label";
          label = "󱄅";
          name = "nix";
        }
        {
          type = "workspaces";
          all_monitors = false;
        }
        {
          type = "launcher";
          show_names = false;
          show_icons = true;
        }
      ];
      center = [
        {
          type = "clock";
          format = "%R - %a %d.";
        }
      ];
      end = [
        {
          type = "custom";
          class = "screenshot";
          bar = [
            {
              type = "button";
              name = "screenshot-btn";
              label = "";
              on_click = "!${
                self.packages.${system}.waybar-screenshot
              }/bin/waybar-screenshot";
            }
          ];
        }
        {
          type = "sys_info";
          format = [
            "   {cpu_percent}% | {temp_c:coretemp-Package-id-0}°C"
            "   {memory_percent}% | {memory_used} GB"
          ];
          interval = {
            cpu = 1;
            temps = 2;
            memory = 2;
          };
        }
        { type = "tray"; }
        {
          type = "volume";
          format = "{icon} {percentage}%";
          max_volume = 100;
          icons = {
            volume_high = "󰕾";
            volume_medium = "󰖀";
            volume_low = "󰕿";
            volume_muted = "󰝟";
          };
        }
        {
          type = "notifications";
          show_count = true;
          icons = {
            closed_none = "󰍥";
            closed_some = "󱥂";
            closed_dnd = "󱅯";
            open_none = "󰍡";
            open_some = "󱥁";
            open_dnd = "󱅮";
          };
        }
        {
          type = "custom";
          class = "power-menu";
          bar = [
            {
              type = "button";
              name = "power-btn";
              label = "";
              on_click = "!${pkgs.writeShellScript "power-btn" "${pkgs.procps}/bin/pkill wlogout || ${pkgs.wlogout}/bin/wlogout"}";
            }
          ];
        }
      ];
    };
    style = self.lib.generators.to-css {
      "@define-color" = [
        "color_bg #${base00};"
        "color_bg_dark #${base01};"
        "color_border #${base03};"
        "color_border_active #${base03};"
        "color_text #${base05};"
        "color_urgent #${base08};"
      ];

      "*" = {
        font-family = "Hack Nerd Font";
        font-size = "16px";
        border = "none";
        border-radius = 0;
      };
      "box, menubar, button" = {
        background-color = "@color_bg";
        background-image = "none";
        box-shadow = "none";
      };
      "button, label".color = "@color_text";
      "button:hover".background-color = "@color_bg_dark";
      "scale trough" = {
        min-width = "1px";
        min-height = "2px";
      };

      # -- Main styles --

      ".background".background-color = "transparent";
      "#bar" = {
        background-color = "@color_bg";
        border = "2px solid @color_border";
        border-radius = "8px";
        margin = "5px";
        padding = "2px";
        box-shadow = "0 4px 8px rgba(0, 0, 0, 0.3)";
      };
      "#bar #start, #bar #center, #bar #end" = {
        background-color = "transparent";
      };
      ".container".background-color = "transparent";
      ".widget-container".background-color = "transparent";
      ".widget" = {
        color = "@color_text";
        font-family = "Hack Nerd Font";
        font-size = "16px";
        padding = "0 8px";
      };

      ".popup" = {
        background-color = "@color_bg";
        border = "1px solid @color_border";
        border-radius = "8px";
        padding = "8px";
      };

      # Ensure widgets don't overflow the rounded corners
      "#bar>*".margin = "2px 0";

      # -- start section --
      "#nix" = {
        font-size = "1.5em";
        margin-left = "5px";
        padding = "5px";
        margin-right = "5px";
      };

      # -- clipboard --

      ".clipboard" = {
        margin-left = "5px";
        font-size = "1.1em";
      };

      ".popup-clipboard .item" = {
        padding-bottom = "0.3em";
        border-bottom = "1px solid @color_border";
      };

      # -- clock --

      ".clock" = {
        font-weight = "bold";
        margin-left = "5px";
      };

      ".popup-clock .calendar-clock" = {
        color = "@color_text";
        font-size = "2.5em";
        padding-bottom = "0.1em";
      };

      ".popup-clock .calendar" = {
        background-color = "@color_bg";
        color = "@color_text";
      };

      ".popup-clock .calendar .header" = {
        padding-top = "1em";
        border-top = "1px solid @color_border";
        font-size = "1.5em";
      };

      ".popup-clock .calendar:selected" = {
        background-color = "@color_border_active";
      };

      # -- launcher --

      ".launcher .item".margin-right = "4px";

      ".launcher .item:not(.focused):hover" = {
        background-color = "@color_bg_dark";
      };

      ".launcher .open".border-bottom = "1px solid @color_text";

      ".launcher .focused" = {
        border-bottom = "1px solid @color_border_active";
      };

      ".launcher .urgent".border-bottom-color = "@color_urgent";

      ".popup-launcher".padding = 0;

      ".popup-launcher .popup-item:not(:first-child)".border-top =
        "1px solid @color_border";

      # -- music --

      ".music:hover *".background-color = "@color_bg_dark";
      ".popup-music .album-art".margin-right = "1em";
      ".popup-music .icon-box".margin-right = "0.4em";
      ".popup-music .title .icon, .popup-music .title .label" = {
        font-size = "1.7em";
      };
      ".popup-music .controls *:disabled".color = "@color_border";
      ".popup-music .volume .slider slider".border-radius = "100%";
      ".popup-music .volume .icon".margin-left = "4px";
      ".popup-music .progress .slider slider".border-radius = "100%";

      # notifications

      ".notifications .count" = {
        font-size = "0.6rem";
        background-color = "@color_text";
        color = "@color_bg";
        border-radius = "100%";
        margin-right = "3px";
        margin-top = "3px";
        padding-left = "4px";
        padding-right = "4px";
        opacity = 0.7;
      };

      # -- script --

      ".script".padding-left = "10px";

      # -- sys_info --

      ".sysinfo".margin-left = "10px";

      ".sysinfo .item".margin-left = "5px";

      # -- tray --

      ".tray".margin-left = "10px";

      # -- volume --

      ".popup-volume .device-box" = {
        border-right = "1px solid @color_border";
      };

      # -- workspaces --

      ".workspaces .item.focused" = {
        box-shadow = "inset 0 -3px";
        background-color = "@color_bg_dark";
      };

      ".workspaces .item:hover".box-shadow = "inset 0 -3px";
    };
  };
}
