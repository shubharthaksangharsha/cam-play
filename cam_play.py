#!/usr/bin/env python3
"""Cam Play backend: V4L2 camera discovery, live control, profiles, and JSON API."""

import json
import os
import pathlib
import re
import subprocess
import sys
from typing import Any

CONFIG_DIR = pathlib.Path(os.environ.get("XDG_CONFIG_HOME", pathlib.Path.home() / ".config")) / "cam-play"
PROFILES_PATH = CONFIG_DIR / "profiles.json"

CTRL_RE = re.compile(
    r"^\s*([a-zA-Z0-9_]+)\s+0x[0-9a-fA-F]+\s+\((int|bool|menu|bitmask|rect)\)\s*:\s*(.*)$"
)
MENU_RE = re.compile(r"^\s*(\d+):\s+(.*)$")


def run_cmd(args: list[str]) -> tuple[int, str, str]:
    proc = subprocess.run(args, capture_output=True, text=True)
    return proc.returncode, proc.stdout, proc.stderr


def is_capture_device(dev: str) -> bool:
    rc, out, _ = run_cmd(["v4l2-ctl", "-d", dev, "--info"])
    if rc != 0:
        return False
    # Check Device Caps if present, else Driver/Capabilities
    m = re.search(r"Device Caps\s*:\s*0x[0-9a-fA-F]+\n((?:\s+.*\n)+)", out)
    section = m.group(1) if m else out
    return "Video Capture" in section and "Metadata Capture" not in section


def list_devices() -> list[dict[str, Any]]:
    rc, out, _ = run_cmd(["v4l2-ctl", "--list-devices"])
    if rc != 0:
        return []

    devices: list[dict[str, Any]] = []
    current_name = ""
    current_nodes: list[str] = []

    def flush():
        if not current_name or not current_nodes:
            return
        for node in current_nodes:
            if node.startswith("/dev/video") and is_capture_device(node):
                clean_name = re.sub(r"\s*\([^)]*\)\s*$", "", current_name).strip()
                clean_name = clean_name.split(":")[0].strip()
                devices.append({
                    "device": node,
                    "name": clean_name or node,
                    "rawName": current_name.strip(),
                })
                break

    for line in out.splitlines():
        if not line.strip():
            flush()
            current_name = ""
            current_nodes = []
        elif not line.startswith("\t") and not line.startswith(" "):
            flush()
            current_name = line.rstrip(":")
            current_nodes = []
        else:
            node = line.strip()
            if node.startswith("/dev/"):
                current_nodes.append(node)
    flush()
    return devices


def parse_kv_tokens(rest: str) -> dict[str, Any]:
    info: dict[str, Any] = {"flags": []}
    # Extract flags=...
    flags_m = re.search(r"flags=([a-zA-Z0-9_,\-\s]+)$", rest)
    if flags_m:
        info["flags"] = [f.strip() for f in flags_m.group(1).split(",") if f.strip()]
        rest = rest[:flags_m.start()].strip()

    for key in ("min", "max", "step", "default", "value"):
        m = re.search(rf"\b{key}=(-?\d+)", rest)
        if m:
            info[key] = int(m.group(1))
    return info


def get_controls(device: str) -> list[dict[str, Any]]:
    rc, out, _ = run_cmd(["v4l2-ctl", "-d", device, "--list-ctrls-menus"])
    if rc != 0:
        return []

    controls: list[dict[str, Any]] = []
    current_ctrl: dict[str, Any] | None = None
    section = "User Controls"

    for line in out.splitlines():
        stripped = line.strip()
        if not stripped:
            continue
        if stripped in ("User Controls", "Camera Controls"):
            section = stripped
            current_ctrl = None
            continue

        m = CTRL_RE.match(line)
        if m:
            name, ctype, rest = m.groups()
            if ctype in ("bitmask", "rect"):
                current_ctrl = None
                continue
            kv = parse_kv_tokens(rest)
            ctrl = {
                "name": name,
                "type": ctype,
                "section": section,
                "min": kv.get("min", 0),
                "max": kv.get("max", 1),
                "step": kv.get("step", 1),
                "default": kv.get("default", 0),
                "value": kv.get("value", 0),
                "inactive": "inactive" in kv.get("flags", []),
                "menu": [],
            }
            controls.append(ctrl)
            current_ctrl = ctrl
            continue

        mm = MENU_RE.match(line)
        if mm and current_ctrl is not None and current_ctrl["type"] == "menu":
            current_ctrl["menu"].append({
                "value": int(mm.group(1)),
                "label": mm.group(2).strip(),
            })

    return controls


def get_state(device: str | None = None) -> dict[str, Any]:
    devs = list_devices()
    if not devs:
        return {"ok": True, "devices": [], "selected": "", "controls": []}
    target = device if device and any(d["device"] == device for d in devs) else devs[0]["device"]
    ctrls = get_controls(target)
    for d in devs:
        c = ctrls if d["device"] == target else get_controls(d["device"])
        names = {x["name"] for x in c}
        d["hasZoom"] = "zoom_absolute" in names
        d["hasPanTilt"] = "pan_absolute" in names or "tilt_absolute" in names
    return {
        "ok": True,
        "devices": devs,
        "selected": target,
        "controls": ctrls,
        "profiles": load_profiles().get(target, {}),
    }


def set_controls(device: str, values: dict[str, int]) -> dict[str, Any]:
    if not values:
        return {"ok": True, "device": device, "applied": {}, "controls": get_controls(device)}

    # Ensure auto-modes are disabled before setting manual dependent controls
    ordered: list[tuple[str, int]] = []
    if "white_balance_temperature" in values and "white_balance_automatic" not in values:
        ordered.append(("white_balance_automatic", 0))
    if "focus_absolute" in values and "focus_automatic_continuous" not in values:
        ordered.append(("focus_automatic_continuous", 0))
    if "exposure_time_absolute" in values and "auto_exposure" not in values:
        ordered.append(("auto_exposure", 1))

    for k, v in values.items():
        ordered.append((k, int(v)))

    # Apply auto-mode toggles first, then values
    errors: list[str] = []
    applied: dict[str, int] = {}
    for k, v in ordered:
        rc, _, err = run_cmd(["v4l2-ctl", "-d", device, f"--set-ctrl={k}={v}"])
        if rc == 0:
            applied[k] = v
        else:
            errors.append(f"{k}={v}: {err.strip()}")

    return {
        "ok": len(errors) == 0,
        "device": device,
        "applied": applied,
        "errors": errors,
        "controls": get_controls(device),
    }


def reset_device(device: str) -> dict[str, Any]:
    ctrls = get_controls(device)
    # Reset auto toggles first so dependent controls return to active/default cleanly
    first_keys = ("white_balance_automatic", "focus_automatic_continuous", "auto_exposure")
    ordered = [c for c in ctrls if c["name"] in first_keys] + [c for c in ctrls if c["name"] not in first_keys]
    errors: list[str] = []
    for c in ordered:
        if c["inactive"] and c["name"] not in first_keys:
            continue
        rc, _, err = run_cmd(["v4l2-ctl", "-d", device, f"--set-ctrl={c['name']}={c['default']}"])
        if rc != 0:
            errors.append(f"{c['name']}: {err.strip()}")
    return {
        "ok": len(errors) == 0,
        "device": device,
        "errors": errors,
        "controls": get_controls(device),
    }


def load_profiles() -> dict[str, dict[str, dict[str, int]]]:
    if not PROFILES_PATH.exists():
        return {}
    try:
        return json.loads(PROFILES_PATH.read_text())
    except Exception:
        return {}


def save_profile(device: str, name: str = "default", values: dict[str, int] | None = None) -> dict[str, Any]:
    CONFIG_DIR.mkdir(parents=True, exist_ok=True)
    profiles = load_profiles()
    if values is None:
        ctrls = get_controls(device)
        values = {c["name"]: c["value"] for c in ctrls if not c["inactive"]}
    profiles.setdefault(device, {})[name] = {k: int(v) for k, v in values.items()}
    PROFILES_PATH.write_text(json.dumps(profiles, indent=2) + "\n")
    return {"ok": True, "device": device, "profile": name, "values": profiles[device][name]}


def apply_profile(device: str, name: str = "default") -> dict[str, Any]:
    profiles = load_profiles()
    dev_profiles = profiles.get(device, {})
    if name not in dev_profiles:
        res = reset_device(device)
        res["message"] = "No saved default yet — loaded hardware defaults (click Save Default to store your own)"
        return res
    res = set_controls(device, dev_profiles[name])
    res["message"] = f"Loaded '{name}' profile"
    return res


def api_tools() -> dict[str, Any]:
    return {
        "ok": True,
        "tools": [
            {"name": "get", "args": {"device": "optional /dev/videoN"}, "description": "List cameras and current V4L2 controls."},
            {"name": "set", "args": {"device": "/dev/videoN", "controls": {"zoom_absolute": 200}}, "description": "Set one or more V4L2 controls live."},
            {"name": "reset", "args": {"device": "/dev/videoN"}, "description": "Reset all controls on a camera to hardware defaults."},
            {"name": "save", "args": {"device": "/dev/videoN", "profile": "default"}, "description": "Save current controls as a named profile."},
            {"name": "load", "args": {"device": "/dev/videoN", "profile": "default"}, "description": "Apply a saved profile."},
        ],
    }


def main() -> int:
    args = sys.argv[1:]
    if not args:
        print(json.dumps(get_state(), indent=2))
        return 0

    if args[0] == "api":
        args = args[1:]
    if not args:
        print(json.dumps(get_state(), indent=2))
        return 0

    cmd = args[0]
    payload: dict[str, Any] = {}
    if len(args) > 1:
        try:
            payload = json.loads(args[1])
        except json.JSONDecodeError as e:
            print(json.dumps({"ok": False, "error": f"Invalid JSON: {e}"}))
            return 1

    if cmd == "tools":
        res = api_tools()
    elif cmd == "get":
        res = get_state(payload.get("device"))
    elif cmd == "set":
        dev = payload.get("device")
        if not dev:
            devs = list_devices()
            dev = devs[0]["device"] if devs else ""
        if not dev:
            res = {"ok": False, "error": "No camera device found"}
        else:
            res = set_controls(dev, payload.get("controls", {}))
    elif cmd == "reset":
        dev = payload.get("device") or (list_devices()[0]["device"] if list_devices() else "")
        res = reset_device(dev) if dev else {"ok": False, "error": "No camera device found"}
    elif cmd == "save":
        dev = payload.get("device") or (list_devices()[0]["device"] if list_devices() else "")
        res = save_profile(dev, payload.get("profile", "default"), payload.get("controls")) if dev else {"ok": False, "error": "No camera device found"}
    elif cmd == "load":
        dev = payload.get("device") or (list_devices()[0]["device"] if list_devices() else "")
        res = apply_profile(dev, payload.get("profile", "default")) if dev else {"ok": False, "error": "No camera device found"}
    else:
        res = {"ok": False, "error": f"Unknown command: {cmd}"}

    print(json.dumps(res))
    return 0 if res.get("ok") else 1


if __name__ == "__main__":
    sys.exit(main())
