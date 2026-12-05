# Mail archive: every 15 min mbsync pulls all folders of the owner's four IMAP
# accounts into /var/lib/mail-archiv/Maildir/<account>/ (pull only, nothing is
# ever deleted or changed on the servers). Dovecot serves that Maildir on
# loopback 143 with a global ACL (read + mark seen only); tailscale serve
# publishes it as svc:mail on port 993 with the ts.net certificate.
# Passwords: sops keys mail-archiv-<account> (app passwords) and
# mail-archiv-dovecot (the `doveadm pw` hash for the IMAP login "vino").
# ntfy once when the sync has failed 4 runs in a row (one hour), not every run.
{
  config,
  pkgs,
  ...
}: let
  home = "/var/lib/mail-archiv";
  cred = name: "/run/credentials/mail-archiv.service/${name}";
  account = {
    name,
    host,
    user,
  }: ''
    IMAPAccount ${name}
    Host ${host}
    Port 993
    User ${user}
    PassCmd "cat ${cred "mail-archiv-${name}"}"
    TLSType IMAPS
    CertificateFile /etc/ssl/certs/ca-certificates.crt

    IMAPStore ${name}-far
    Account ${name}

    MaildirStore ${name}-near
    Path ${home}/Maildir/${name}/
    Inbox ${home}/Maildir/${name}/INBOX
    SubFolders Verbatim

    Channel ${name}
    Far :${name}-far:
    Near :${name}-near:
    Patterns *
    Create Near
    Remove None
    Expunge None
    Sync Pull
    SyncState *

  '';
  accounts = [
    {
      name = "ikme";
      host = "mail.infomaniak.com";
      user = "vinobandit@ik.me";
    }
    # Gmail: all folders incl. "[Gmail]/All Mail" (archived mail exists only there); label duplicates cost disk only.
    {
      name = "maxwein01";
      host = "imap.gmail.com";
      user = "maxwein01@gmail.com";
    }
    {
      name = "longneck";
      host = "imap.gmail.com";
      user = "longneck.shortfeet@gmail.com";
    }
    # Uni Wien (ZID guide): imap.univie.ac.at, SSL/TLS, login is the u:account UserID.
    {
      name = "univie";
      host = "imap.univie.ac.at";
      user = "a12432609";
    }
  ];
  mbsyncrc = pkgs.writeText "mbsyncrc" (pkgs.lib.concatMapStrings account accounts);

  sync = pkgs.writeShellApplication {
    name = "mail-archiv-sync";
    runtimeInputs = [pkgs.isync pkgs.curl pkgs.coreutils];
    text = ''
      fails=${home}/sync-fails
      if mbsync -c ${mbsyncrc} -a; then
        rm -f "$fails"
        exit 0
      fi
      n=$(( $(cat "$fails" 2>/dev/null || echo 0) + 1 ))
      echo "$n" >"$fails"
      if [ "$n" -eq 4 ]; then
        curl -fsS -H "Authorization: Bearer $NTFY_TOKEN" -H "Title: Mail-Archiv" \
          -d "Mail-Abgleich schlägt seit einer Stunde fehl: journalctl -u mail-archiv" "$NTFY_URL/$NTFY_TOPIC" >/dev/null || true
      fi
      # exit 0 like wohnung: the error is in the journal and on ntfy, and a failed unit would make lab-update roll the whole deploy back
      exit 0
    '';
  };

  dovecotConf = pkgs.writeText "dovecot.conf" (builtins.replaceStrings ["@passwd@" "@home@"] [config.sops.templates."mail-archiv-dovecot.passwd".path home] (builtins.readFile ./dovecot.conf));
in {
  sops = {
    secrets = pkgs.lib.genAttrs (map (a: "mail-archiv-${a.name}") accounts ++ ["mail-archiv-dovecot"]) (_: {});
    templates."mail-archiv-dovecot.passwd" = {
      owner = "dovecot2";
      mode = "0400";
      content = "vino:${config.sops.placeholder."mail-archiv-dovecot"}\n";
    };
  };

  users.users.mail-archiv = {
    isSystemUser = true;
    group = "mail-archiv";
    inherit home;
  };
  users.groups.mail-archiv = {};

  systemd.tmpfiles.rules =
    [
      "d ${home} 0700 mail-archiv mail-archiv -"
      "d ${home}/index 0700 mail-archiv mail-archiv -"
      # Dovecot's own INBOX is the Maildir root: keep it an empty, valid maildir.
      "d ${home}/Maildir 0700 mail-archiv mail-archiv -"
      "d ${home}/Maildir/cur 0700 mail-archiv mail-archiv -"
      "d ${home}/Maildir/new 0700 mail-archiv mail-archiv -"
      "d ${home}/Maildir/tmp 0700 mail-archiv mail-archiv -"
    ]
    # mbsync does not create a store's Path, only the folders inside it.
    ++ map (a: "d ${home}/Maildir/${a.name} 0700 mail-archiv mail-archiv -") accounts;

  systemd.services.mail-archiv = {
    description = "Pull all mail accounts into the lab mail archive";
    after = ["ntfy-seed.service" "network-online.target"];
    requires = ["ntfy-seed.service"];
    wants = ["network-online.target"];
    serviceConfig = {
      Type = "oneshot";
      User = "mail-archiv";
      Group = "mail-archiv";
      LoadCredential = map (a: "mail-archiv-${a.name}:${config.sops.secrets."mail-archiv-${a.name}".path}") accounts;
      EnvironmentFile = "/var/lib/mcbots/ntfy/publisher.env";
      Environment = ["NTFY_URL=http://127.0.0.1:2586" "NTFY_TOPIC=mcbots"];
      ExecStart = "${sync}/bin/mail-archiv-sync";
      # the first full pull of four mailboxes can take hours
      TimeoutStartSec = "6h";
      ReadWritePaths = [home];
      ProtectSystem = "strict";
      ProtectHome = true;
      PrivateTmp = true;
      PrivateDevices = true;
      NoNewPrivileges = true;
      CapabilityBoundingSet = "";
      ProtectKernelTunables = true;
      ProtectKernelModules = true;
      ProtectKernelLogs = true;
      ProtectControlGroups = true;
      ProtectClock = true;
      ProtectHostname = true;
      LockPersonality = true;
      MemoryDenyWriteExecute = true;
      RestrictRealtime = true;
      RestrictSUIDSGID = true;
      RestrictNamespaces = true;
      RestrictAddressFamilies = ["AF_UNIX" "AF_INET" "AF_INET6"];
      SystemCallArchitectures = "native";
      SystemCallFilter = ["@system-service" "~@privileged"];
      UMask = "0077";
    };
  };

  systemd.timers.mail-archiv = {
    wantedBy = ["timers.target"];
    timerConfig = {
      OnBootSec = "5min";
      OnUnitActiveSec = "15min";
    };
  };

  services.dovecot2 = {
    enable = true;
    # dovecot.conf is 2.4 syntax; the module's default package is 2.3 below stateVersion 26.05
    package = pkgs.dovecot;
    configFile = dovecotConf;
    # the module asserts these even with configFile; keep them equal to dovecot.conf
    settings = {
      dovecot_config_version = "2.4.5";
      dovecot_storage_version = "2.4.5";
    };
  };

  # Same pattern as tailnet-https.nix, but raw TCP: Tailscale terminates TLS on 993, Dovecot gets plain IMAP on loopback.
  systemd.services.lab-services = {
    script = ''
      if ! timeout 30 tailscale serve --service=svc:mail --tls-terminated-tcp=993 tcp://127.0.0.1:143; then
        echo "WARNING: could not advertise svc:mail (imap); define the service (tcp:993, tag:lab-svc) in the Tailscale admin console, then restart lab-services" >&2
      fi
    '';
    preStop = "timeout 30 tailscale serve clear svc:mail || true\n";
  };
}
