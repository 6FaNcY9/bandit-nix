{pkgs, ...}: let
  # Virtual 7.1 for headphones (Linux stand-in for Dolby Atmos for Headphones):
  # each channel is placed by a sofa spatializer and mixed down to stereo.
  # Based on PipeWire's upstream spatializer-7.1 example (not shipped in 1.6.11).
  # [channel azimuth mixer-gain]; azimuth 0 = front, 90 = left, 270 = right.
  surroundChannels = [
    ["FL" 30.0 1.0]
    ["FR" 330.0 1.0]
    ["FC" 0.0 1.0]
    # LFE carries no direction; halve it so it does not boom on headphones.
    ["LFE" 0.0 0.5]
    ["RL" 150.0 1.0]
    ["RR" 210.0 1.0]
    ["SL" 90.0 1.0]
    ["SR" 270.0 1.0]
  ];
  ch = builtins.elemAt;
  surroundIndexed = pkgs.lib.imap1 (i: c: {inherit i c;}) surroundChannels;
in {
  security.rtkit.enable = true;

  services.pipewire = {
    enable = true;
    pulse.enable = true;
    alsa = {
      enable = true;
      support32Bit = true;
    };
    jack.enable = true;

    extraConfig.pipewire."92-low-latency" = {
      # PipeWire expects flat dot-notation keys, not nested attrsets.
      # Nested attrsets generate {"default":{"clock":{...}}} which is silently ignored.
      "context.properties" = {
        "default.clock.rate" = 48000;
        "default.clock.quantum" = 1024;
        "default.clock.min-quantum" = 32;
        "default.clock.max-quantum" = 8192;
      };
    };

    extraConfig.pipewire."90-virtual-surround"."context.modules" = [
      {
        name = "libpipewire-module-filter-chain";
        flags = ["nofail"];
        args = {
          "node.description" = "Virtual Surround 7.1";
          "media.name" = "Virtual Surround 7.1";
          "filter.graph" = {
            nodes =
              map ({c, ...}: {
                type = "sofa";
                label = "spatializer";
                name = "sp${ch c 0}";
                config = {
                  filename = "${pkgs.libmysofa}/share/libmysofa/MIT_KEMAR_normal_pinna.sofa";
                  blocksize = 256;
                  tailsize = 8192;
                };
                control = {
                  "Azimuth" = ch c 1;
                  "Elevation" = 0.0;
                  "Radius" = 3.0;
                };
              })
              surroundIndexed
              ++ map (side: {
                type = "builtin";
                label = "mixer";
                name = "mix${side}";
                control = builtins.listToAttrs (map ({
                    i,
                    c,
                  }: {
                    name = "Gain ${toString i}";
                    value = ch c 2;
                  })
                  surroundIndexed);
              }) ["L" "R"];
            links =
              builtins.concatMap ({
                i,
                c,
              }: [
                {
                  output = "sp${ch c 0}:Out L";
                  input = "mixL:In ${toString i}";
                }
                {
                  output = "sp${ch c 0}:Out R";
                  input = "mixR:In ${toString i}";
                }
              ])
              surroundIndexed;
            inputs = map ({c, ...}: "sp${ch c 0}:In") surroundIndexed;
            outputs = ["mixL:Out" "mixR:Out"];
          };
          "capture.props" = {
            "node.name" = "effect_input.virtual_surround_71";
            "media.class" = "Audio/Sink";
            "audio.channels" = 8;
            "audio.position" = map (c: ch c 0) surroundChannels;
          };
          # No target.object: follows the default (stereo) sink, e.g. the headset.
          "playback.props" = {
            "node.name" = "effect_output.virtual_surround_71";
            "node.passive" = true;
            "audio.channels" = 2;
            "audio.position" = ["FL" "FR"];
          };
        };
      }
    ];
  };
}
