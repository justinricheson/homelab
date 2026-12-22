#!/usr/bin/env bash

# After installation, enable Launch at Login in SwiftBar settings.

set -euo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
PLUGIN=syncthing.15s.py

if ! command -v brew >/dev/null; then
  echo "ERROR: Install Homebrew from https://brew.sh first." >&2
  exit 1
fi

if ! curl --noproxy '*' --max-time 2 -fs http://127.0.0.1:8384/rest/noauth/health >/dev/null; then
  if [[ -d /Applications/Syncthing.app ]]; then
    echo "ERROR: Start Syncthing.app or remove it before using the Homebrew service." >&2
    exit 1
  fi
  brew list --formula syncthing >/dev/null 2>&1 || brew install --formula syncthing
  brew services start syncthing
fi

command -v python3 >/dev/null || brew install python
[[ -d /Applications/SwiftBar.app ]] || brew install --cask swiftbar

plugin_dir="$(defaults read com.ameba.SwiftBar PluginDirectory 2>/dev/null || true)"
if [[ -z "$plugin_dir" ]]; then
  plugin_dir="$HOME/Library/Application Support/SwiftBar/Plugins"
  mkdir -p -m 700 "$plugin_dir"
  defaults write com.ameba.SwiftBar PluginDirectory -string "$plugin_dir"
fi
plugin_dir="${plugin_dir/#\~/$HOME}"

# SwiftBar may have a different PATH from the login shell.
temp_plugin="$(mktemp)"
trap 'rm -f "$temp_plugin"' EXIT
sed "1s|^#!.*|#!$(command -v python3)|" "$DIR/$PLUGIN" > "$temp_plugin"
install -m 700 "$temp_plugin" "$plugin_dir/$PLUGIN"

if pgrep -x SwiftBar >/dev/null; then
  open -g "swiftbar://refreshplugin?name=$PLUGIN"
else
  open -g -a SwiftBar
fi

echo "Installed $plugin_dir/$PLUGIN"
echo "Enable Launch at Login in SwiftBar settings to show the indicator after login."
