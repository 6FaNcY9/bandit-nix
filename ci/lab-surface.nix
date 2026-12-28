# bandit-lab attack-surface contract (decisions D4-D6, docs/SECURITY-PLAN.md):
# the host firewall opens ports on tailscale0 only, container-published ports are
# bound to loopback or the tailnet address, and the public tunnel never carries
# SSH. Docker's DNAT runs before the INPUT chain, so firewall settings do not
# restrict published container ports; the bind address is the control.
{
  pkgs,
  lib,
  repoConfig,
  lab,
}: let
  fw = lab.networking.firewall;
  tailnetIp = repoConfig.lab.tailscaleIp;
  noPorts = x: (x.allowedTCPPorts or []) == [] && (x.allowedUDPPorts or []) == [] && (x.allowedTCPPortRanges or []) == [] && (x.allowedUDPPortRanges or []) == [];
  otherInterfaces = lib.attrNames (lib.filterAttrs (n: _: n != "tailscale0") fw.interfaces);

  publishedPorts =
    lib.concatLists (lib.mapAttrsToList (name: c: map (p: {inherit name p;}) (c.ports or [])) lab.virtualisation.oci-containers.containers)
    # Podman (quadlet) publishes through its own DNAT rules, so the same bind-address rule applies.
    ++ lib.concatLists (lib.mapAttrsToList (name: c: map (p: {inherit name p;}) c.containerConfig.publishPorts) lab.virtualisation.quadlet.containers)
    # In a pod the pod publishes the ports, not its containers.
    ++ lib.concatLists (lib.mapAttrsToList (name: c: map (p: {inherit name p;}) c.podConfig.publishPorts) lab.virtualisation.quadlet.pods);
  badPublished = lib.filter (x: !(lib.hasPrefix "127.0.0.1:" x.p || lib.hasPrefix "${tailnetIp}:" x.p)) publishedPorts;

  tunnelTargets = lib.concatMap (t: map (v: toString (v.service or v)) (lib.attrValues t.ingress)) (lib.attrValues lab.services.cloudflared.tunnels);
  sambaAllow = lab.services.samba.settings.global."hosts allow";
  lanRules = p: lib.filter (lib.hasInfix "-p ${p} ") (lib.splitString "\n" fw.extraCommands);
in
  # rawConfig replaces the generated unit text, so neither the port rule above nor the
  # hardening defaults (modules/server/containers.nix) could see what it publishes.
  assert lib.assertMsg (lib.all (c: c.rawConfig == null) (lib.attrValues lab.virtualisation.quadlet.containers ++ lib.attrValues lab.virtualisation.quadlet.pods)) "quadlet containers and pods must not use rawConfig";
  assert lib.assertMsg (lab.virtualisation.quadlet.containers.aiia-redis.containerConfig.noNewPrivileges && lab.virtualisation.quadlet.containers.aiia-ghost.containerConfig.noNewPrivileges) "aiia-redis and aiia-ghost must retain no-new-privileges";
  # ntfy listens on all addresses only so the bots container can reach it via its Docker gateway
  # (owner-approved 2026-10-10); then the firewall may admit 2586 from the mcbots subnet and nothing else.
  assert lib.assertMsg (
    lab.services.ntfy-sh.settings.auth-default-access
    == "deny-all"
    && (lab.services.ntfy-sh.settings.listen-http
      == "127.0.0.1:2586"
      || (lab.services.ntfy-sh.settings.listen-http
        == "0.0.0.0:2586"
        && lib.hasInfix "iptables -A nixos-fw -s 10.250.77.0/29 -p tcp --dport 2586 -j nixos-fw-accept" fw.extraCommands
        && lib.length (lib.splitString "--dport 2586" fw.extraCommands) == 2))
  ) "ntfy must listen on loopback, or on all addresses with the firewall admitting port 2586 only from the mcbots subnet, and keep deny-all access";
  # mrija-watch, handy-finden, werkbank-app and firma reuse the same two users on their own topics (services/ntfy); no new users.
  assert lib.assertMsg (lab.services.ntfy-sh.settings.auth-access == ["mcbots:mcbots:wo" "phone:mcbots:ro" "mcbots:mrija:wo" "phone:mrija:ro" "mcbots:handy:wo" "phone:handy:ro" "mcbots:werkbank:wo" "phone:werkbank:ro" "mcbots:firma:wo" "phone:firma:ro"]) "ntfy must grant only topic-scoped publisher and reader access";
  assert lib.assertMsg (!lab.services.openssh.openFirewall) "sshd must not open the firewall globally; port 22 is allowed on tailscale0 only";
  # NixOS hands out automatic subuid ranges from 100000 without seeing pinned ones: only vino may
  # have one, so it cannot run into aiia-deploy's pinned range.
  assert lib.assertMsg (lib.all (n: n == repoConfig.workstation.username) (lib.attrNames (lib.filterAttrs (_: u: u.autoSubUidGidRange) lab.users.users))) "only ${repoConfig.workstation.username} may have an automatic subuid range (aiia-deploy's is pinned)";
  # Albert's deploy account (services/aiia-create/deploy.nix): one key, bound to his PC's address, the
  # gate and restrict; no groups, no sudo rule; sshd admits the account only from that address.
  assert lib.assertMsg (let
    u = lab.users.users.aiia-deploy;
    ip = lab.bandit-lab.inferenceHosts.albert.address;
    keys = u.openssh.authorizedKeys.keys;
  in
    u.extraGroups
    == []
    && u.openssh.authorizedKeys.keyFiles == []
    && lib.length keys == 1
    && lib.hasPrefix ''from="${ip}",restrict,command="/nix/store/'' (lib.head keys)
    && lib.elem "aiia-deploy@${ip}" lab.services.openssh.settings.AllowUsers
    && !(lib.elem "aiia-deploy" lab.services.openssh.settings.AllowUsers)
    && !(lib.any (r: lib.elem "aiia-deploy" (r.users or [])) lab.security.sudo.extraRules)
    && lib.all (o: lib.hasInfix "-I OUTPUT -m owner --uid-owner ${o} -j aiia-deploy-out" lab.networking.firewall.extraCommands)
    [(toString u.uid) "${toString (lib.head u.subUidRanges).startUid}-${toString ((lib.head u.subUidRanges).startUid + (lib.head u.subUidRanges).count - 1)}"]) "aiia-deploy must have one key bound to Albert's address, the gate and restrict, no groups, no sudo rule, and its uid and subuids must go through the aiia-deploy-out filter";
  assert lib.assertMsg (lib.all (p: lib.elem p fw.interfaces.tailscale0.allowedTCPPorts) [22 139 445]) "tailscale0 must allow SSH (22) and SMB (139, 445)";
  # Minecraft (phase 5.5): Velocity's game port and voice chat, on tailscale0 only; Paper and RCON stay off every list.
  # While the stack is switched off (hosts/bandit-lab/default.nix) both ports must be closed everywhere.
  assert lib.assertMsg (
    if lab.bandit-lab.minecraft.enable
    then lib.elem 25565 fw.interfaces.tailscale0.allowedTCPPorts && lib.elem 24454 fw.interfaces.tailscale0.allowedUDPPorts
    else !(lib.elem 25565 (fw.allowedTCPPorts ++ fw.interfaces.tailscale0.allowedTCPPorts) || lib.elem 24454 (fw.allowedUDPPorts ++ fw.interfaces.tailscale0.allowedUDPPorts) || lib.hasInfix "25565" fw.extraCommands)
  ) "tailscale0 must allow Velocity (25565/tcp) and voice chat (24454/udp) while Minecraft is on, and nothing may open them while it is off";
  # Tailnet DNS (services/dns): Blocky answers on the tailnet address only, and port 53 opens on tailscale0 only.
  assert lib.assertMsg (lab.services.blocky.settings.ports.dns == "${tailnetIp}:53" && lib.elem 53 fw.interfaces.tailscale0.allowedUDPPorts && lib.elem 53 fw.interfaces.tailscale0.allowedTCPPorts) "Blocky must listen on ${tailnetIp}:53 only, with port 53 open on tailscale0";
  # Blocky's query log (owner request 2026-11-16): Postgres over the Unix socket, 7 days, no TCP listener.
  assert lib.assertMsg (lab.services.blocky.settings.queryLog.type == "postgresql" && lab.services.blocky.settings.queryLog.logRetentionDays == 7) "Blocky must log to Postgres and keep 7 days only";
  assert lib.assertMsg (lab.services.blocky.settings.ports.http == "${tailnetIp}:4000") "Blocky HTTP (metrics + API) must bind the tailnet address ${tailnetIp}:4000";
  assert lib.assertMsg (!(lib.elem 4000 fw.interfaces.tailscale0.allowedTCPPorts)) "Blocky HTTP port 4000 must not be open on tailscale0 (proxy network only)";
  assert lib.assertMsg (lib.elem "malware" lab.services.blocky.settings.blocking.clientGroupsBlock.default) "Blocky must block the malware list for everyone";
  assert lib.assertMsg (lib.hasInfix "host=/run/postgresql" lab.services.blocky.settings.queryLog.target) "Blocky must reach Postgres over the Unix socket, not TCP";
  assert lib.assertMsg (!(lab.services.postgresql.enableTCPIP or false)) "Postgres must not listen on TCP beyond loopback";
  # Tailscale's UDP port is open on the uplink only (services/webhost), never on a guest's ve-* link.
  assert lib.assertMsg (lib.hasInfix "iptables -w -A nixos-fw -i enp44s0 -p udp --dport 41641 -j nixos-fw-accept" fw.extraCommands && lib.hasInfix "ip6tables -w -A nixos-fw -i enp44s0 -p udp --dport 41641 -j nixos-fw-accept" fw.extraCommands && lib.length (lib.splitString "-i enp44s0 -p udp --dport 41641" fw.extraCommands) == 3) "the Tailscale UDP port 41641 must be open on enp44s0 only, once for IPv4 and once for IPv6";
  assert lib.assertMsg (lib.length (lib.splitString "--dport 8109" fw.extraCommands) == 3 && lib.hasInfix "iptables -w -A nixos-fw -i wlo1 -s 192.168.0.0/24 -p tcp --dport 8109 -j nixos-fw-accept" fw.extraCommands && lib.hasInfix "iptables -w -A nixos-fw -i enp44s0 -s 192.168.0.0/24 -p tcp --dport 8109 -j nixos-fw-accept" fw.extraCommands) "the model share (TCP 8109) may be open to the home LAN 192.168.0.0/24 on wlo1 and enp44s0 only, IPv4 only";
  assert lib.assertMsg (noPorts fw) "the global firewall lists must be empty: open ports per interface, on tailscale0 only";
  # podman+ carries only aardvark DNS (53): with netavark's nftables driver the NixOS Podman module opens it (dns.openFirewall).
  assert lib.assertMsg (lib.all (i: noPorts fw.interfaces.${i}) (lib.remove "podman+" otherInterfaces)) "no interface other than tailscale0 may open ports (found: ${toString otherInterfaces})";
  assert lib.assertMsg (lib.all (i: i == "tailscale0" || i == "podman+" && lib.all (p: p == 53) (fw.interfaces.${i}.allowedTCPPorts ++ fw.interfaces.${i}.allowedUDPPorts) && fw.interfaces.${i}.allowedTCPPortRanges == [] && fw.interfaces.${i}.allowedUDPPortRanges == []) (lib.attrNames fw.interfaces)) "podman+ may open port 53 (container DNS) only";
  assert lib.assertMsg (badPublished == []) "Container-published ports must bind 127.0.0.1 or ${tailnetIp}, never all interfaces: ${toString (map (x: "${x.name} ${x.p}") badPublished)}";
  assert lib.assertMsg (!(lib.any (lib.hasPrefix "ssh://") tunnelTargets)) "the public Cloudflare tunnel must not publish SSH (Tailscale is the admin path)";
  assert lib.assertMsg (fw.enable && !lab.networking.nftables.enable && fw.trustedInterfaces == ["lo"]) "the iptables firewall must be on, with no trusted interface besides lo (a trusted tailscale0 would open every port)";
  # Lab drives over the home LAN (2026-12-10): the firewall admits SMB from two PCs by MAC only
  # (slayer, albert; sounds-share/lan.nix); the /24 in `hosts allow` is defense in depth behind that gate.
  assert lib.assertMsg (sambaAllow == "127.0.0.1 ::1 100.64.0.0/10 fd7a:115c:a1e0::/48 192.168.0.0/24" && lab.services.samba.settings.global."hosts deny" == "ALL") "Samba 'hosts allow' must be exactly loopback, the tailnet and the home /24 (gated by MAC in the firewall), and 'hosts deny' must be ALL";
  assert lib.assertMsg (lib.all (p: lib.length (lanRules p) == 4 && lib.all (l: lib.any (m: lib.hasInfix "-m mac --mac-source ${m} " l) ["bc:fc:e7:06:32:55" "60:cf:84:cc:7d:2a"]) (lanRules p)) ["tcp --dport 445"]) "SMB 445 may open beyond tailscale0 only for the MACs of slayer and albert (on enp44s0 and wlo1), never by address";
  assert lib.assertMsg (lab.services.samba.settings.Daten."valid users" == "sounds" && lab.services.samba.settings.Daten."guest ok" == "no") "share Daten must be for user sounds only, never guest";
  assert lib.assertMsg (lab.services.samba.settings.global."server smb encrypt" == "desired") "Samba must offer encryption (server smb encrypt = desired) now that SMB runs over the LAN";
  # The PCs reach the lab as bandit-lab.heim (blocky); mDNS .local never resolved there.
  assert lib.assertMsg (!lab.services.avahi.enable) "avahi must stay off: the PCs use bandit-lab.heim, not .local";
  # SearXNG for the recherche skill (services/searxng): agents reach it over ssh, nobody else.
  assert lib.assertMsg (!lab.services.searx.enable || (lab.services.searx.settings.server.bind_address == "127.0.0.1" && !lab.services.searx.openFirewall)) "SearXNG must listen on loopback only and must not open the firewall";
  assert lib.assertMsg (lab.services.resolved.settings.Resolve.LLMNR == "false" && lab.services.resolved.settings.Resolve.MulticastDNS == "false") "LLMNR and mDNS must stay off on the server";
    pkgs.runCommand "lab-surface" {nativeBuildInputs = [pkgs.gnugrep pkgs.yq-go pkgs.python3 pkgs.bash pkgs.gnused lab.services.ntfy-sh.package];} ''
      python3 ${./ntfy-test.py} ${pkgs.writeText "ntfy-seed.sh" lab.systemd.services.ntfy-seed.script} ${lab.environment.etc."ntfy/server.yml".source}
      touch "$out"
    ''
