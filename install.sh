#!/bin/bash
# Install Cam Play into the Omarchy shell.
# Safe to re-run.
set -euo pipefail

APP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLUGIN_ID="cam.play"
PLUGIN_DIR="$HOME/.config/omarchy/plugins/$PLUGIN_ID"
MENU_EXT="${XDG_CONFIG_HOME:-$HOME/.config}/omarchy/extensions/omarchy-menu.jsonc"

step() { printf '\n\033[1;36m==>\033[0m %s\n' "$*"; }
ok() { printf '    \033[32m✓\033[0m %s\n' "$*"; }

step "Command"
mkdir -p "$HOME/.local/bin" "$HOME/.local/share/applications"
chmod +x "$APP_DIR/bin/cam-play" "$APP_DIR/cam_play.py"
ln -sfn "$APP_DIR/bin/cam-play" "$HOME/.local/bin/cam-play"
ok "~/.local/bin/cam-play"

step "Omarchy plugin"
if [[ $APP_DIR != "$PLUGIN_DIR" ]]; then
  mkdir -p "$PLUGIN_DIR"
  cp "$APP_DIR/manifest.json" "$APP_DIR/CamPlay.qml" "$APP_DIR/cam_play.py" "$PLUGIN_DIR/"
fi
chmod +x "$PLUGIN_DIR/cam_play.py"
omarchy-shell shell rescanPlugins >/dev/null 2>&1 || true
sleep 0.4
omarchy plugin enable "$PLUGIN_ID"
ok "$PLUGIN_ID enabled"

step "Omarchy menu"
mkdir -p "$(dirname "$MENU_EXT")"
if [[ ! -f $MENU_EXT ]]; then
  printf '{\n}\n' >"$MENU_EXT"
fi
if ! grep -q '"trigger.hardware.cam-play"' "$MENU_EXT"; then
  python3 - "$MENU_EXT" <<'PY'
import pathlib, re, sys
path = pathlib.Path(sys.argv[1])
snippet = '''  "trigger.hardware.cam-play": {"icon":"󰄀","label":"Cam Play","action":"omarchy-shell shell summon cam.play '{}'","description":"Live zoom, pan, tilt, and camera controls"},
'''
text = path.read_text()
idx = text.rfind("}")
if idx < 0:
    path.write_text("{\n" + snippet + "}\n")
else:
    inner = text[:idx]
    probe = re.sub(r"//.*?$", "", inner, flags=re.M)
    probe = re.sub(r"/\*.*?\*/", "", probe, flags=re.S).rstrip()
    comma = ",\n" if re.search(r'[:\]]\s*$', probe) else ""
    path.write_text(inner.rstrip() + comma + "\n" + snippet + "}\n")
PY
fi
ok "Trigger → Hardware → Cam Play"

step "App launcher"
cat >"$HOME/.local/share/applications/cam-play.desktop" <<EOF
[Desktop Entry]
Name=Cam Play
Comment=Live zoom, pan, tilt, and camera controls
Exec=$HOME/.local/bin/cam-play
Icon=camera-web
Terminal=false
Type=Application
Categories=AudioVideo;Video;Settings;Utility;
EOF
ok "Cam Play in the app launcher"

printf '\n\033[1;32mDone.\033[0m Open \033[1mTrigger → Hardware → Cam Play\033[0m or run \033[1mcam-play\033[0m.\n'
