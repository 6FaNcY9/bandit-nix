# systemd hardening the lab's own small services share. Use: serviceConfig = haertung.streng // { ... };
# what a service needs differently it sets itself, that wins.
rec {
  # no privileges, no home, no kernel knobs; talks over unix sockets and IP
  basis = {
    NoNewPrivileges = true;
    CapabilityBoundingSet = "";
    ProtectHome = true;
    ProtectKernelTunables = true;
    ProtectKernelModules = true;
    ProtectControlGroups = true;
    ProtectClock = true;
    LockPersonality = true;
    RestrictRealtime = true;
    RestrictAddressFamilies = ["AF_UNIX" "AF_INET" "AF_INET6"];
  };
  # for jobs that run as the owner or write to disk: only their own state is writable
  nurEigenes =
    basis
    // {
      ProtectSystem = "strict";
      PrivateTmp = true;
      RestrictSUIDSGID = true;
    };
  # for services with their own user and no need for devices or odd system calls
  streng =
    basis
    // {
      PrivateDevices = true;
      ProtectKernelLogs = true;
      ProtectHostname = true;
      RestrictNamespaces = true;
      SystemCallArchitectures = "native";
      SystemCallFilter = ["@system-service" "~@privileged"];
      UMask = "0077";
    };
}
