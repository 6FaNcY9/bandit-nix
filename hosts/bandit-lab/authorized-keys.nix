# The owner's SSH keys for the workstation user; bandit-lab and bandit-pi both import this list.
[
  "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIHOfT8hlUovvRJtHh5YKJzBhHZSK05WLGERQIq0H7GDt vino@bandit-homelab"
  "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAICJrs3e5pVxii8m//+jkERrWMM02MdfCisnPE+BLZvUx phone@bandit-lab"
  # Owner phone (Termux); the same key opens the laptop (modules/desktop/phone-link.nix).
  "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIBtD+QBx9uxrRUIc03jxejS62Mdhl2kgz4mRbkPyeq8S phone@pong"
  # Owner station slayerpc, Windows account vino; the same key opens the laptop (phone-link.nix), bound to its tailnet IPs
  # (.99 = node slayerpc-1 after a re-login, 2026-12-11).
  ''from="100.76.40.98,100.76.40.99" ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIJW6a1Ku+KiolefVmYbJPYYin0wQBul7waOi6rxnf9HW vino@SlayerPC''
]
