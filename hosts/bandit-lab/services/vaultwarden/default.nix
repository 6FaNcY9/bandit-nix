{
  config,
  pkgs,
  repoConfig,
  ...
}: let
  username = repoConfig.workstation.username;
  # Compiled by Vaultwarden into the vaultwarden.css served to the web vault.
  vaultwardenTemplates = pkgs.writeTextDir "scss/user.vaultwarden.scss.hbs" (
    builtins.readFile ./gruvbox.scss.hbs
  );
in {
  systemd.tmpfiles.rules = [
    "d /srv/containers/vaultwarden 0750 ${username} users -"
    "d /srv/containers/vaultwarden/data 0750 ${username} users -"
  ];

  # Declared here instead of modules/server/sops.nix so the token is only decrypted on
  # bandit-lab — the laptop never uses it and should never hold it.
  sops.secrets."vaultwarden-admin-token" = {
    mode = "0400";
  };
  # The ik.me mailbox that also sends the wohnung mails; the address stays out of this public repo.
  sops.secrets."vaultwarden-smtp-user" = {
    mode = "0400";
  };
  sops.secrets."vaultwarden-smtp-password" = {
    mode = "0400";
  };

  sops.templates."vaultwarden.env" = {
    mode = "0400";
    # Podman reads this environment file when the container is created.
    restartUnits = ["vaultwarden.service"];
    content = ''
      ADMIN_TOKEN=${config.sops.placeholder."vaultwarden-admin-token"}
      SIGNUPS_ALLOWED=false
      INVITATIONS_ALLOWED=true
      DOMAIN=https://vault.atmosphaere.at
      IP_HEADER=CF-Connecting-IP
      SMTP_HOST=mail.infomaniak.com
      SMTP_PORT=465
      SMTP_SECURITY=force_tls
      SMTP_FROM=${config.sops.placeholder."vaultwarden-smtp-user"}
      SMTP_FROM_NAME=Vaultwarden
      SMTP_USERNAME=${config.sops.placeholder."vaultwarden-smtp-user"}
      SMTP_PASSWORD=${config.sops.placeholder."vaultwarden-smtp-password"}
    '';
  };

  # Quadlet container (phase 4): hardened by default, running as the data
  # owner on the podman proxy network; Traefik reaches it on loopback.
  virtualisation.quadlet.containers.vaultwarden.containerConfig = {
    # 1.37.5 (2026-11-01): needed by current Bitwarden clients.
    image = "docker.io/vaultwarden/server@sha256:4fe17f415f90087377d37c755e0ea3cf189dcc6794e49cdd2a9adbb4937d9e1f";
    # /srv/containers/vaultwarden is owned by vino (1000:100); as non-root the
    # server cannot bind 80, so it listens on 8080 inside the pod namespace.
    user = "1000:100";
    networks = [config.virtualisation.quadlet.networks.proxy.ref];
    publishPorts = ["127.0.0.1:8222:8080"];
    # The unit is active only once the image's health check passes, so the
    # deploy health gate and Traefik never see a half-started vault.
    notify = "healthy";
    # The OCI image drops its Dockerfile HEALTHCHECK, so restate it here.
    healthCmd = "/healthcheck.sh";
    healthInterval = "10s";
    volumes = [
      "/srv/containers/vaultwarden/data:/data"
      "${vaultwardenTemplates}:/templates:ro"
    ];
    environments = {
      # Websockets ride the main port since 1.29 (WEBSOCKET_ENABLED is gone).
      TEMPLATES_FOLDER = "/templates";
      ROCKET_PORT = "8080";
    };
    environmentFiles = [config.sops.templates."vaultwarden.env".path];
  };
}
