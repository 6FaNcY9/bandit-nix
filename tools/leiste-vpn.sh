#!/usr/bin/env bash
# Watches NetworkManager for the desktop bar (modules/user/desktop/leiste): one line whenever a connection starts, stops,
# appears, changes or goes, or NetworkManager itself comes or goes. Only listens; the bar then asks for its VPN list again.
set -euo pipefail

exec grep --line-buffered -oE 'Connection\.Active\.StateChanged|\.Settings\.(NewConnection|ConnectionRemoved)|\.Settings\.Connection\.Updated|^The name .*' \
  < <(exec gdbus monitor --system --dest org.freedesktop.NetworkManager)
