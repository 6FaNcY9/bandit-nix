# Firmenzentrale (svc:firma): all documents and the bookkeeping of the owner's one-person business.
# Paperless-ngx stores, reads (OCR) and searches the documents; app/ is a small stdlib-Python service on top:
# booking proposals from the lab's own Ollama, one-click confirm, invoices, limits, deadlines, year end.
# Access: the tailnet grant on tag:lab-firma, and the Paperless login of the owner for both parts.
# Only code and public law in here. Documents, amounts and firma.toml live under /var/lib and /srv/firma.
# Runbook: docs/runbooks/firma-zentrale.md
{
  config,
  lib,
  pkgs,
  repoConfig,
  ...
}: let
  cfg = config.bandit-lab.firma;
  haertung = import ../haertung.nix;
  tailnet = lib.removePrefix "bandit-lab." repoConfig.lab.tailnetFqdn;
  url = "https://firma.${tailnet}";
  besitzer = repoConfig.workstation.username;
  ordner = "/var/lib/firma";
  eingang = "/srv/firma";
  sicherung = "/var/backup/firma";
  firma = pkgs.writeShellApplication {
    name = "firma";
    runtimeInputs = [pkgs.typst (pkgs.callPackage ../ntfy/lab-push.nix {})];
    text = ''exec ${pkgs.python3}/bin/python3 -I -B ${./app} "$@"'';
  };
  ntfy = {
    NTFY_URL = "http://127.0.0.1:2586";
    NTFY_TOPIC = "firma";
  };
  umgebung =
    ntfy
    // {
      PAPERLESS_URL = "http://127.0.0.1:${toString config.services.paperless.port}";
      # directly, never through the bnet router: that one may hand a job to someone else's PC
      OLLAMA_URL = "http://127.0.0.1:11434";
      URSPRUNG = url;
      BESITZER = besitzer;
      FONTS = "${pkgs.dejavu_fonts}/share/fonts/truetype";
      PORT = toString cfg.port;
      DATABOX =
        if cfg.databox.enable
        then "1"
        else "0";
    };
  # everything that runs as the user firma and talks to Paperless
  dienst = befehl: extra:
    lib.recursiveUpdate {
      after = ["firma-token.service" "ntfy-seed.service"];
      requires = ["firma-token.service"];
      wants = ["ntfy-seed.service"];
      environment = umgebung;
      serviceConfig =
        haertung.streng
        // {
          User = "firma";
          Group = "firma";
          StateDirectory = "firma";
          StateDirectoryMode = "0700";
          ReadWritePaths = ["${eingang}/hinweise"];
          ProtectSystem = "strict";
          PrivateTmp = true;
          EnvironmentFile = "/var/lib/mcbots/ntfy/publisher.env";
          LoadCredential =
            ["token:/var/lib/firma-token/token"]
            ++ lib.optional cfg.databox.enable "databox:${config.sops.templates."firma-databox.json".path}";
          ExecStart = "${firma}/bin/firma ${befehl}";
        };
    }
    extra;
  auftrag = befehl: beschreibung:
    dienst befehl {
      description = beschreibung;
      serviceConfig = {
        Type = "oneshot";
        TimeoutStartSec = "30min";
      };
    };
in {
  options.bandit-lab.firma = {
    port = lib.mkOption {
      type = lib.types.port;
      default = 28990;
      description = "Loopback port of the page /zentrale/.";
    };
    databox.enable = lib.mkEnableOption ''
      the daily look into the FinanzOnline DataBox. Needs a web service user and a Herstellerkennung
      in the sops keys firma-databox-{tid,benid,pin,herstellerid}, see docs/runbooks/firma-zentrale.md'';
  };

  config = {
    services.paperless = {
      enable = true;
      address = "127.0.0.1";
      consumptionDir = "${eingang}/eingang";
      database.createLocally = true;
      settings = {
        PAPERLESS_URL = url;
        # app/ talks to it on loopback; PAPERLESS_URL alone would admit only the public name
        PAPERLESS_ALLOWED_HOSTS = "127.0.0.1,localhost";
        PAPERLESS_OCR_LANGUAGE = "deu+eng";
        PAPERLESS_CONSUMER_RECURSIVE = true;
        # eingang/<name>/file gets the tag <name>: ordner, mail, archiv
        PAPERLESS_CONSUMER_SUBDIRS_AS_TAGS = true;
        PAPERLESS_DATE_ORDER = "DMY";
        # Receipts are kept for 7 years (BAO § 132): nothing is ever deleted by the system.
        PAPERLESS_EMPTY_TRASH_TASK_CRON = "disable";
        PAPERLESS_EMPTY_TRASH_DELAY = 36500;
        # Paperless' own AI could be pointed at a cloud service.
        PAPERLESS_AI_ENABLED = false;
      };
      # Consistent copy with checksums for the backup (backup/shared.nix) and for document_importer.
      exporter = {
        enable = true;
        directory = "${sicherung}/export";
        onCalendar = "03:40";
      };
    };

    users.users.firma = {
      isSystemUser = true;
      group = "firma";
      home = ordner;
    };
    users.groups.firma = {};
    # The owner drops files into eingang/ordner with scp; Paperless takes them away.
    # Not extraGroups: services/webhost forces that list for the owner, so an entry here would be dropped.
    users.groups.paperless.members = [besitzer];

    systemd = {
      tmpfiles.settings = {
        "10-paperless"."${eingang}/eingang".d.mode = "2770";
        "09-firma" = {
          ${eingang}.d = {
            user = "root";
            group = "root";
            mode = "0755";
          };
          ${ordner}.d = {
            user = "firma";
            group = "firma";
            mode = "0700";
          };
          # closed for everyone else on the lab: the export holds every document
          ${sicherung}.d = {
            user = "paperless";
            group = "paperless";
            mode = "0700";
          };
        };
        "11-firma" =
          lib.genAttrs (map (n: "${eingang}/eingang/${n}") ["ordner" "mail" "archiv"]) (_: {
            d = {
              user = "paperless";
              group = "paperless";
              mode = "2770";
            };
          })
          // {
            # same file system as eingang, so that a finished file moves over in one step
            "${eingang}/tmp".d = {
              user = "mail-archiv";
              group = "paperless";
              mode = "2770";
            };
            "${eingang}/hinweise".d = {
              user = "mail-archiv";
              group = "firma";
              mode = "2770";
            };
          };
      };

      services = {
        # A fresh Paperless lets the first visitor create the admin account. This user exists before that,
        # so the sign-up stays closed; its token is what the jobs below use.
        firma-token = {
          description = "Service user and API token for the Firmenzentrale";
          # The scheduler migrates the database first. No `requires`: the nightly export stops Paperless, and a
          # job that pulls this unit in must not start Paperless again, that would abort the export.
          after = ["paperless-scheduler.service"];
          before = ["paperless-web.service"];
          requiredBy = ["paperless-web.service"];
          path = [config.services.paperless.manage pkgs.coreutils];
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            StateDirectory = "firma-token";
            StateDirectoryMode = "0700";
            UMask = "0077";
            TimeoutStartSec = "10min";
          };
          script = ''
            paperless-manage shell -v 0 -c '
            from django.contrib.auth.models import User
            from rest_framework.authtoken.models import Token
            u, neu = User.objects.get_or_create(username="firma-dienst")
            if neu:
                u.set_unusable_password()
            # A document uploaded on the web page belongs to the account of the owner, and only a superuser sees
            # those without a grant per document. The token never leaves this host.
            u.is_superuser = True
            u.save()
            print("TOKEN=" + Token.objects.get_or_create(user=u)[0].key)
            ' > "$STATE_DIRECTORY/roh"
            sed -n 's/^TOKEN=//p' "$STATE_DIRECTORY/roh" > "$STATE_DIRECTORY/token"
            rm "$STATE_DIRECTORY/roh"
            test -s "$STATE_DIRECTORY/token"
          '';
        };

        paperless-exporter.serviceConfig.UMask = "0077";

        firma-web = dienst "web" {
          description = "Page of the Firmenzentrale";
          wantedBy = ["multi-user.target"];
          serviceConfig.Restart = "on-failure";
        };
        firma-vorschlag = auftrag "vorschlag" "Booking proposals for new documents";
        firma-wacht = auftrag "wacht" "Limits, deadlines and open invoices to ntfy";
        firma-databox = lib.mkIf cfg.databox.enable (auftrag "databox" "New entries in the FinanzOnline DataBox");

        # Same pattern as mail-archiv (svc:mail): one Service, Paperless at / and the page at /zentrale.
        lab-services = {
          script = ''
            if ! { timeout 30 tailscale serve --service=svc:firma --https=443 ${umgebung.PAPERLESS_URL} \
              && timeout 30 tailscale serve --service=svc:firma --https=443 --set-path=/zentrale http://127.0.0.1:${umgebung.PORT}/zentrale; }; then
              echo "WARNING: could not advertise svc:firma; define the service (tcp:443, tag:lab-firma) in the Tailscale admin console, then restart lab-services" >&2
            fi
          '';
          preStop = "timeout 30 tailscale serve clear svc:firma || true\n";
        };

        # Reads the mail archive as its owner; the page and Paperless never see a mailbox, only what this job hands on.
        firma-post = {
          description = "Receipts from the mail archive to the Paperless inbox";
          after = ["mail-archiv.service"];
          environment = {
            MAILDIR = "/var/lib/mail-archiv/Maildir";
          };
          serviceConfig =
            haertung.streng
            // {
              Type = "oneshot";
              User = "mail-archiv";
              Group = "mail-archiv";
              SupplementaryGroups = ["paperless" "firma"];
              StateDirectory = "firma-post";
              StateDirectoryMode = "0700";
              ReadWritePaths = [eingang];
              ReadOnlyPaths = ["/var/lib/mail-archiv"];
              ProtectSystem = "strict";
              PrivateTmp = true;
              PrivateNetwork = true;
              UMask = "0007";
              ExecStart = "${firma}/bin/firma post";
              TimeoutStartSec = "30min";
            };
        };
      };

      timers = let
        alle = sek: {
          wantedBy = ["timers.target"];
          timerConfig = {
            OnBootSec = "3min";
            OnUnitInactiveSec = sek;
          };
        };
      in {
        firma-vorschlag = alle "2min";
        firma-post = alle "5min";
        firma-wacht = {
          wantedBy = ["timers.target"];
          timerConfig = {
            OnCalendar = "08:00";
            Persistent = true;
          };
        };
        firma-databox = lib.mkIf cfg.databox.enable {
          wantedBy = ["timers.target"];
          timerConfig = {
            OnCalendar = "07:00";
            RandomizedDelaySec = "20min";
          };
        };
      };
    };

    sops = lib.mkIf cfg.databox.enable {
      secrets = lib.genAttrs (map (k: "firma-databox-${k}") ["tid" "benid" "pin" "herstellerid"]) (_: {});
      templates."firma-databox.json".content = builtins.toJSON (lib.genAttrs ["tid" "benid" "pin" "herstellerid"] (k: config.sops.placeholder."firma-databox-${k}"));
    };
  };
}
