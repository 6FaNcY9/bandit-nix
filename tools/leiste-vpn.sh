#!/usr/bin/env bash
# Watches NetworkManager for the desktop bar (modules/user/desktop/leiste): one line whenever a connection starts, stops,
# appears, changes or goes, or NetworkManager itself comes or goes. Only listens; the bar then asks for its VPN list again.
set -euo pipefail

# The bar's unit has KillMode=process: nobody else ends them when it dies. The signal comes when the parent goes, also after kill -9.
exec setpriv --pdeathsig TERM grep --line-buffered -oE 'Connection\.Active\.StateChanged|\.Settings\.(NewConnection|ConnectionRemoved)|\.Settings\.Connection\.Updated|^The name .*' \
  < <(exec setpriv --pdeathsig TERM gdbus monitor --system --dest org.freedesktop.NetworkManager)
