# Search page for Albert's sample library (metadata only, no audio) as
# svc:samples, see tailnet-https.nix. Datasette on loopback, read-only:
# --immutable opens the DB without locks or writes. No login of its own: the
# tailnet policy grant on svc:samples is the access control (like daten).
# The DB is built on the laptop (~/cluster/albert-samples-db/to_db.py) and
# copied in by hand: /var/lib/private/samples/albert-samples.db (DynamicUser
# state dir), then `systemctl restart samples`.
{pkgs, ...}: let
  # asgi-csrf is marked broken with python-multipart >= 0.0.26 (simonw/asgi-csrf#38,
  # form parsing in its POST check). This instance only serves GETs on an
  # immutable DB with no login or write plugins, and datasette's own tests pass.
  # shortcut: drop this override once nixpkgs unbreaks asgi-csrf.
  python = pkgs.python3.override {
    self = python;
    packageOverrides = _: prev: {
      asgi-csrf = prev.asgi-csrf.overridePythonAttrs (o: {
        meta = o.meta // {broken = false;};
        doCheck = false;
      });
    };
  };
  datasette = python.pkgs.toPythonApplication python.pkgs.datasette;
  metadata = pkgs.writeText "samples-metadata.json" (builtins.toJSON {
    title = "Albert Samples";
    databases.albert-samples.tables.files.facets = ["kind" "type_guess" "key_guess" "drive"];
  });
in {
  systemd.services.samples = {
    description = "Datasette search page for Albert's sample library";
    after = ["network.target"];
    wantedBy = ["multi-user.target"];
    # The DB is copied in by hand; until then the unit stays inactive instead of failing.
    unitConfig.ConditionPathExists = "/var/lib/private/samples/albert-samples.db";
    serviceConfig = {
      DynamicUser = true;
      StateDirectory = "samples";
      ExecStart = "${datasette}/bin/datasette serve --host 127.0.0.1 --port 8001 --immutable /var/lib/samples/albert-samples.db --metadata ${metadata} --setting sql_time_limit_ms 5000 --setting facet_time_limit_ms 2000";
      Restart = "on-failure";
      NoNewPrivileges = true;
      CapabilityBoundingSet = "";
      ProtectHome = true;
      PrivateDevices = true;
      PrivateTmp = true;
      ProtectKernelTunables = true;
      ProtectKernelModules = true;
      ProtectKernelLogs = true;
      ProtectControlGroups = true;
      ProtectClock = true;
      ProtectHostname = true;
      LockPersonality = true;
      RestrictRealtime = true;
      RestrictNamespaces = true;
      RestrictAddressFamilies = ["AF_UNIX" "AF_INET" "AF_INET6"];
      SystemCallArchitectures = "native";
      SystemCallFilter = ["@system-service" "~@privileged"];
      UMask = "0077";
    };
  };
}
