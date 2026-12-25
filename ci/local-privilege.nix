# Local privilege contract: no process running as the workstation user may
# reach root without a password. Evaluation-time assertions only.
{
  pkgs,
  lib,
  hosts,
}: let
  sudoRulesWithNopasswd = config:
    lib.filter (rule: lib.any (cmd: lib.elem "NOPASSWD" (cmd.options or [])) (rule.commands or []))
    config.security.sudo.extraRules;

  # Polkit uses the first rule that returns a result. Take the text after the
  # first mention of the libvirt manage action; authentication must be demanded
  # before the first auto-approval (Result.YES) that follows it.
  libvirtRequiresAuth = rules: let
    mentions = lib.splitString "org.libvirt.unix.manage" rules;
  in
    lib.length mentions
    == 1
    || lib.hasInfix "AUTH_ADMIN" (lib.head (lib.splitString "Result.YES" (lib.elemAt mentions 1)));

  # A root key may only run its forced command, from a pinned address, without forwarding. lab-admin's
  # forced command is a logged root shell with a terminal (owner decision 2026-12-11, hosts/bandit-lab/lab-admin.nix).
  # Only the lab-admin wrapper may add pty (a comma never occurs in the key itself).
  rootKeyIsBound = key:
    lib.all (opt: lib.hasInfix opt key) [''from="'' ''command="'' "restrict"]
    && (!(lib.hasInfix ",pty" key) || lib.hasInfix "-lab-admin-remote\",restrict,pty " key);

  checkHost = name: config:
    assert lib.assertMsg (!(lib.hasInfix "NOPASSWD" config.security.sudo.extraConfig))
    "${name}: security.sudo.extraConfig must not grant NOPASSWD (a NOPASSWD nixos-rebuild is passwordless root via --flake /tmp/x)";
    assert lib.assertMsg (sudoRulesWithNopasswd config == [])
    "${name}: security.sudo.extraRules must not contain NOPASSWD commands";
    assert lib.assertMsg config.security.sudo.wheelNeedsPassword
    "${name}: wheel members must need a password for sudo";
    assert lib.assertMsg (libvirtRequiresAuth config.security.polkit.extraConfig)
    "${name}: the first polkit rule mentioning org.libvirt.unix.manage must demand authentication (NixOS's own libvirtd rule auto-approves it; ours must come first)";
    assert lib.assertMsg (lib.unique config.nix.settings.trusted-users == ["root"])
    "${name}: nix trusted-users must be [\"root\"] (a trusted Nix user is root-equivalent)";
    assert lib.assertMsg (!config.services.openssh.enable || lib.elem config.services.openssh.settings.PermitRootLogin ["no" "forced-commands-only"])
    "${name}: sshd PermitRootLogin must be \"no\" or \"forced-commands-only\"";
    assert lib.assertMsg (config.services.openssh.settings.AllowUsers == null || !(lib.elem "root" config.services.openssh.settings.AllowUsers))
    "${name}: sshd AllowUsers may name root only with an address (root@<ip>), never bare";
    assert lib.assertMsg (config.users.users.root.openssh.authorizedKeys.keyFiles == [] && lib.all rootKeyIsBound config.users.users.root.openssh.authorizedKeys.keys)
    "${name}: every root SSH key must be bound to one forced command, the laptop's address and restrict (from=, command=, restrict)"; true;
  # The btmon wrapper (bt-log) may only add CAP_NET_RAW for the capture group: no setuid, nothing for others.
  btmon = hosts.bandit.config.security.wrappers.btmon;
  membersOf = config: g:
    lib.unique ((config.users.groups.${g}.members or [])
      ++ lib.attrNames (lib.filterAttrs (_: u: u.group == g || lib.elem g u.extraGroups) config.users.users));
  mcpNames = ["context7-mcp" "firecrawl-mcp"];
  mcpIn = host: lib.filter (p: lib.elem (lib.getName p) mcpNames) hosts.${host}.config.environment.systemPackages;
in
  assert lib.all (name: checkHost name hosts.${name}.config) (lib.attrNames hosts);
  assert lib.assertMsg (lib.length (mcpIn "bandit") == 2)
  "bandit must ship both MCP wrappers (nixos/mcp.nix)";
  assert lib.assertMsg (mcpIn "bandit-lab" == [])
  "bandit-lab must not ship the laptop's MCP wrappers (it has neither their secrets nor a use for them)";
  assert lib.assertMsg (!btmon.setuid && !btmon.setgid && btmon.group == "wireshark" && btmon.permissions == "u+rx,g+x" && btmon.capabilities == "cap_net_raw+ep")
  "bandit: the btmon wrapper must be cap_net_raw+ep for group wireshark only (no setuid/setgid, no access for others)";
  assert lib.assertMsg (membersOf hosts.bandit-lab.config "users" == membersOf hosts.bandit-lab.config "wheel")
  "bandit-lab: group users is for the administrators only; give other accounts their own group";
    pkgs.runCommand "local-privilege" {nativeBuildInputs = [pkgs.gnugrep];} ''
      # The MCP wrappers must run inside the bubblewrap helper and must never
      # fetch code at run time.
      for w in ${lib.concatMapStringsSep " " (p: "${p}/bin/*") (mcpIn "bandit")}; do
        grep -q mcp-sandbox "$w" || { echo "$w does not use mcp-sandbox" >&2; exit 1; }
        if grep -qE 'npx|nix shell' "$w"; then echo "$w fetches code at run time" >&2; exit 1; fi
      done
      touch "$out"
    ''
