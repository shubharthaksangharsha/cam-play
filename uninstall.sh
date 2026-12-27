#!/bin/bash
set -euo pipefail

rm -f "$HOME/.local/bin/cam-play"
rm -f "$HOME/.local/share/applications/cam-play.desktop"
omarchy plugin disable cam.play >/dev/null 2>&1 || true
rm -rf "$HOME/.config/omarchy/plugins/cam.play"
echo "Uninstalled Cam Play."
