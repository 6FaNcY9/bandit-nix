{
  config,
  lib,
  pkgs,
  ...
}: let
  colors = config.lib.stylix.colors.withHashtag;
  rgb = color: "rgb(${lib.removePrefix "#" color})";
  # Same text size as Waybar (Stylix desktop size, pt -> px).
  fontSize = builtins.floor (config.stylix.fonts.sizes.desktop * 4 / 3);
  # One line height for the title strip and the groupbar.
  stripHeight = builtins.floor (config.stylix.fonts.sizes.desktop * 4 / 3 * 1.5);
in {
  # Stylix's Hyprland target is disabled in home/theme.nix; this module owns
  # the window-manager palette so each Hyprland color has one definition.
  wayland.windowManager.hyprland = {
    enable = true;
    # Installed system-wide by programs.hyprland in nixos/desktop.nix.
    package = null;
    portalPackage = null;
    xwayland.enable = true;
    # Hyprland 0.57 removes the legacy .conf format. Keep Nix as the source of
    # truth while Home Manager renders the supported native Lua configuration.
    configType = "lua";
    # Title strip on every window (official plugin, built for this Hyprland).
    plugins = [pkgs.hyprlandPlugins.hyprbars];

    settings = {
      monitor = {
        _args = [
          {
            output = "";
            mode = "preferred";
            position = "auto";
            scale = 1;
          }
        ];
      };

      config = {
        general = {
          # 10 px everywhere: to the screen and bar edges and 2 x 5 between tiles.
          gaps_in = 5;
          gaps_out = 10;
          border_size = 2;
          layout = "dwindle";
          resize_on_border = true;
          extend_border_grab_area = 10;
          hover_icon_on_border = true;

          col = {
            # One focus colour (config.look.focus), readable from a distance; unfocused
            # borders blend into the title strip. The rainbow stays only in hyprlock.
            active_border = rgb config.look.focus;
            inactive_border = rgb colors.base01;
            nogroup_border = rgb colors.base01;
            nogroup_border_active = rgb config.look.text.base0E;
          };

          snap = {
            enabled = true;
            window_gap = 10;
            monitor_gap = 10;
            respect_gaps = true;
          };
        };

        decoration = {
          rounding = 2;
          dim_inactive = false;
          blur.enabled = false;
          shadow.enabled = false;
        };

        dwindle = {
          preserve_split = true;
        };

        master = {
          mfact = 0.66;
          new_status = "slave";
          orientation = "left";
        };

        group = {
          auto_group = true;
          insert_after_current = true;
          focus_removed_window = true;
          drag_into_group = 2;
          merge_groups_on_drag = true;
          merge_groups_on_groupbar = true;

          col = {
            border_active = rgb config.look.focus;
            border_inactive = rgb colors.base02;
            border_locked_active = rgb colors.base0E;
            border_locked_inactive = rgb colors.base02;
          };

          groupbar = {
            enabled = true;
            font_family = config.stylix.fonts.monospace.name;
            font_size = fontSize;
            # Filled tabs: the active one is look.block (as the active workspace), the rest grey.
            gradients = true;
            height = stripHeight;
            indicator_height = 0;
            stacked = false;
            render_titles = true;
            scrolling = true;
            rounding = 2;
            gradient_rounding = 2;
            gaps_in = 2;
            gaps_out = 2;
            text_color = rgb config.look.block.text;
            text_color_inactive = rgb colors.base04;
            text_color_locked_active = rgb colors.base05;
            text_color_locked_inactive = rgb colors.base04;

            col = {
              active = rgb config.look.block.fill;
              inactive = rgb colors.base01;
              locked_active = rgb colors.base0E;
              locked_inactive = rgb colors.base01;
            };
          };
        };

        # Focused title colour and the no-strip rule for groups: rules.nix.
        plugin.hyprbars = {
          bar_height = stripHeight;
          bar_color = rgb colors.base01;
          col.text = rgb colors.base04;
          bar_text_font = config.stylix.fonts.monospace.name;
          bar_text_size = fontSize;
          bar_text_align = "left";
          bar_padding = 10;
          # The strip sits inside the window and the border wraps it.
          bar_part_of_window = true;
          bar_precedence_over_border = true;
        };

        misc = {
          background_color = rgb colors.base00;
          disable_hyprland_logo = true;
        };

        # Flat, snappy, retro aesthetic — no window-open/close/move animation.
        animations.enabled = false;

        input = {
          # Hyprland does not inherit the virtual-console keymap. Keep the
          # graphical session on the Austrian layout used by the previous i3
          # configuration instead of falling back to XKB's US default.
          kb_layout = "at";

          touchpad = {
            natural_scroll = true;
            disable_while_typing = true;
            tap_to_click = true;
          };
          accel_profile = "adaptive";
        };
      };
    };
  };
}
