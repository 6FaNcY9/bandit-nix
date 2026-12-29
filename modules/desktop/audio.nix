{pkgs, ...}: let
  # Virtual 7.1 for headphones (Linux stand-in for Dolby Atmos for Headphones):
  # each channel is convolved with a binaural room response (BRIR) and mixed to stereo.
  # ASH Listening Set v9.6, CC BY-NC-SA 4.0 (private use only, so fetched, not committed).
  ashHrir = pkgs.runCommand "ash-hrir-9.6" {nativeBuildInputs = [pkgs.unzip];} ''
    unzip -j ${pkgs.fetchurl {
      url = "https://github.com/ShanonPearce/ASH-Listening-Set/releases/download/v9.6/ASH-Listening-Set-9.6-Pipewire-Files.zip";
      hash = "sha256-AFY8BlSSyvG3p3zlZQRJyHe+xrYL9WTmuGeJvdbM8rM=";
    }} \
      'ASH-Listening-Set-9.6/Pipewire/hrir/_ASH_Listening_Room_KEMAR-N.wav' \
      'ASH-Listening-Set-9.6/Pipewire/hrir/_Control_Room_1.wav' -d $out
  '';
  # [channel left-ear right-ear gain-factor]; ears are HeSuVi 14ch WAV channels.
  surroundChannels = [
    ["FL" 0 1 1.0]
    ["FR" 8 7 1.0]
    ["FC" 6 13 1.0]
    # LFE carries no direction: use the FC response at half gain so it does not boom.
    ["LFE" 6 13 0.5]
    ["RL" 4 5 1.0]
    ["RR" 12 11 1.0]
    ["SL" 2 3 1.0]
    ["SR" 10 9 1.0]
  ];
  ch = builtins.elemAt;
  surroundIndexed = pkgs.lib.imap1 (i: c: {inherit i c;}) surroundChannels;
  # gain level-matches each room (band energy 200 Hz-5 kHz, measured).
  ashSink = {
    id,
    description,
    wav,
    gain,
  }: {
    name = "libpipewire-module-filter-chain";
    flags = ["nofail"];
    args = {
      "node.description" = description;
      "media.name" = description;
      "filter.graph" = {
        nodes =
          map ({c, ...}: {
            type = "builtin";
            label = "copy";
            name = "copy${ch c 0}";
          })
          surroundIndexed
          ++ builtins.concatMap ({c, ...}:
            map (ear: {
              type = "builtin";
              label = "convolver";
              name = "conv${ch c 0}_${ear}";
              config = {
                filename = "${ashHrir}/${wav}";
                channel = ch c (
                  if ear == "L"
                  then 1
                  else 2
                );
                blocksize = 256;
                tailsize = 4096;
              };
            }) ["L" "R"])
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
                value = gain * ch c 3;
              })
              surroundIndexed);
          }) ["L" "R"];
        links =
          builtins.concatMap ({
            i,
            c,
          }:
            builtins.concatMap (ear: [
              {
                output = "copy${ch c 0}:Out";
                input = "conv${ch c 0}_${ear}:In";
              }
              {
                output = "conv${ch c 0}_${ear}:Out";
                input = "mix${ear}:In ${toString i}";
              }
            ]) ["L" "R"])
          surroundIndexed;
        inputs = map ({c, ...}: "copy${ch c 0}:In") surroundIndexed;
        outputs = ["mixL:Out" "mixR:Out"];
      };
      "capture.props" = {
        "node.name" = "effect_input.${id}";
        "media.class" = "Audio/Sink";
        "audio.channels" = 8;
        "audio.position" = map (c: ch c 0) surroundChannels;
      };
      # No target.object: follows the default (stereo) sink, e.g. the headset.
      "playback.props" = {
        "node.name" = "effect_output.${id}";
        "node.passive" = true;
        "audio.channels" = 2;
        "audio.position" = ["FL" "FR"];
      };
    };
  };
  # Music mode (like Dolby's "Music" preset): stereo in, bass/treble shelf, then the
  # listening-room response for FL/FR only, so no fake centre smears the mix.
  musicSink = {
    name = "libpipewire-module-filter-chain";
    flags = ["nofail"];
    args = {
      "node.description" = "Musik";
      "media.name" = "Musik";
      "filter.graph" = {
        nodes =
          builtins.concatMap (c: [
            {
              type = "builtin";
              label = "bq_lowshelf";
              name = "low${c}";
              control = {
                "Freq" = 105.0;
                "Q" = 0.7;
                "Gain" = 3.0;
              };
            }
            {
              type = "builtin";
              label = "bq_highshelf";
              name = "high${c}";
              control = {
                "Freq" = 8000.0;
                "Q" = 0.7;
                "Gain" = 2.5;
              };
            }
          ]) ["FL" "FR"]
          ++ builtins.concatMap ({c, ...}:
            map (ear: {
              type = "builtin";
              label = "convolver";
              name = "conv${ch c 0}_${ear}";
              config = {
                filename = "${ashHrir}/_ASH_Listening_Room_KEMAR-N.wav";
                channel = ch c (
                  if ear == "L"
                  then 1
                  else 2
                );
                blocksize = 256;
                tailsize = 4096;
              };
            }) ["L" "R"])
          (pkgs.lib.take 2 surroundIndexed)
          ++ map (side: {
            type = "builtin";
            label = "mixer";
            name = "mix${side}";
            # shortcut: gain set by ear after 0.4 clipped, not measured; re-measure if it clips again.
            control = {
              "Gain 1" = 0.22;
              "Gain 2" = 0.22;
            };
          }) ["L" "R"];
        links =
          map (c: {
            output = "low${c}:Out";
            input = "high${c}:In";
          }) ["FL" "FR"]
          ++ builtins.concatMap ({
            i,
            c,
          }:
            builtins.concatMap (ear: [
              {
                output = "high${ch c 0}:Out";
                input = "conv${ch c 0}_${ear}:In";
              }
              {
                output = "conv${ch c 0}_${ear}:Out";
                input = "mix${ear}:In ${toString i}";
              }
            ]) ["L" "R"])
          (pkgs.lib.take 2 surroundIndexed);
        inputs = ["lowFL:In" "lowFR:In"];
        outputs = ["mixL:Out" "mixR:Out"];
      };
      "capture.props" = {
        "node.name" = "effect_input.musik";
        "media.class" = "Audio/Sink";
        "audio.channels" = 2;
        "audio.position" = ["FL" "FR"];
      };
      "playback.props" = {
        "node.name" = "effect_output.musik";
        "node.passive" = true;
        "audio.channels" = 2;
        "audio.position" = ["FL" "FR"];
      };
    };
  };
in {
  security.rtkit = {
    enable = true;
    # PipeWire takes its RLIMIT_RTTIME from here. With the default of 200 ms the kernel may kill it when the laptop is
    # under heavy load (SIGKILL on 2026-12-16, 23 and 25). A thread that really hangs is still stopped after 2 s.
    args = ["--rttime-usec-max=2000000"];
  };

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
      (ashSink {
        id = "surround_raum";
        description = "Surround Raum";
        wav = "_ASH_Listening_Room_KEMAR-N.wav";
        gain = 0.48;
      })
      (ashSink {
        id = "surround_regie";
        description = "Surround Regie";
        wav = "_Control_Room_1.wav";
        gain = 0.41;
      })
      musicSink
    ];
  };
}
