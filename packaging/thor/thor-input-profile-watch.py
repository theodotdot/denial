#!/usr/bin/env python3
"""Switch the InputPlumber profile between Thor shell and game passthrough.

In a Denial session the controller normally drives the shell through
`denial.yaml`. A game or Android (Droidloom) window needs the physical pad as
an ordinary controller, so this watcher loads `denial-game.yaml` while such a
window is focused and returns to `denial.yaml` when the shell owns input or
another window is focused.

The shell publishes its input ownership with `$XDG_RUNTIME_DIR/denial-thor-shell-input`;
the watcher also reads Denial's focused window from `denialctl windows`.
"""
from __future__ import annotations

import argparse
import json
import os
import re
import shutil
import subprocess
import sys
import time

try:
    import dbus
except ImportError:
    dbus = None

SERVICE = "org.shadowblip.InputPlumber"
IFACE = "org.shadowblip.Input.CompositeDevice"


def run(cmd: list[str], timeout: float = 4.0) -> str | None:
    try:
        result = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)
    except (OSError, subprocess.SubprocessError):
        return None
    return result.stdout.strip() if result.returncode == 0 else None


def config_home() -> str:
    return os.environ.get("XDG_CONFIG_HOME") or os.path.expanduser("~/.config")


def composite_devices() -> list[str]:
    tree = run(["busctl", "--system", "tree", SERVICE])
    if not tree:
        return []
    return sorted(set(re.findall(r"(/org/\S*CompositeDevice\d+)", tree)))


def dbus_string(raw: str | None) -> str:
    if not raw:
        return ""
    raw = raw.strip()
    if raw.startswith("s "):
        raw = raw[2:].strip()
        try:
            value = json.loads(raw)
        except json.JSONDecodeError:
            return raw.strip('"')
        return value if isinstance(value, str) else ""
    return raw.strip('"')


def is_thor_controller(name: str, capabilities: str) -> bool:
    lowered = name.casefold()
    return "Gamepad:" in capabilities and (
        "thor" in lowered or "rsinput" in lowered
    )


def select_thor_device(candidates: list[tuple[str, str, str]]) -> str | None:
    matches = [
        path
        for path, name, capabilities in candidates
        if is_thor_controller(name, capabilities)
    ]
    # Fail closed when no Thor controller exists or the bus exposes more than
    # one: loading a keyboard-only profile on another composite would remove
    # that device's controller input.
    return matches[0] if len(matches) == 1 else None


def find_composite_device() -> str | None:
    candidates = []
    for path in composite_devices():
        name = dbus_string(
            run(["busctl", "--system", "get-property", SERVICE, path, IFACE, "Name"])
        )
        capabilities = (
            run(
                [
                    "busctl",
                    "--system",
                    "get-property",
                    SERVICE,
                    path,
                    IFACE,
                    "Capabilities",
                ]
            )
            or ""
        )
        candidates.append((path, name, capabilities))
    return select_thor_device(candidates)


def get_profile(path: str) -> tuple[str, str] | None:
    name = run(
        ["busctl", "--system", "get-property", SERVICE, path, IFACE, "ProfileName"]
    )
    if name is None:
        return None
    profile_path = run(
        ["busctl", "--system", "get-property", SERVICE, path, IFACE, "ProfilePath"]
    )
    return (
        name.strip('s" '),
        profile_path.strip('s" ') if profile_path else "",
    )


def load_profile(path: str, profile_path: str) -> bool:
    return (
        run(
            [
                "busctl",
                "--system",
                "call",
                SERVICE,
                path,
                IFACE,
                "LoadProfilePath",
                "s",
                profile_path,
            ]
        )
        is not None
    )


class Plumber:
    """Persistent InputPlumber D-Bus client; loading a profile costs ~10 ms."""

    def __init__(self, device: str) -> None:
        self.device = device
        self._iface = None
        self._props = None
        if dbus is not None:
            try:
                obj = dbus.SystemBus().get_object(SERVICE, device)
                self._iface = dbus.Interface(obj, IFACE)
                self._props = dbus.Interface(
                    obj, "org.freedesktop.DBus.Properties"
                )
            except Exception:
                self._iface = None
                self._props = None

    def profile_path(self) -> str | None:
        if self._props is not None:
            try:
                return str(self._props.Get(IFACE, "ProfilePath"))
            except Exception:
                pass
        current = get_profile(self.device)
        return current[1] if current else None

    def load(self, profile_path: str) -> bool:
        if self._iface is not None:
            try:
                self._iface.LoadProfilePath(profile_path)
                return True
            except Exception:
                pass
        return load_profile(self.device, profile_path)


def denial_ctl() -> str | None:
    configured = (
        os.environ.get("DENIAL_CONTROL_TOOL", "").strip()
        or os.environ.get("DENIAL_PC_CONTROL_BINARY", "").strip()
    )
    candidates = [
        configured,
        os.path.expanduser("~/.cache/denial/pc-build/rust/release/denialctl"),
        shutil.which("denialctl") or "",
    ]
    for candidate in candidates:
        if candidate and os.access(candidate, os.X_OK):
            return candidate
    return None


def denial_windows() -> dict | None:
    ctl = denial_ctl()
    if not ctl:
        return None
    out = run([ctl, "--json", "windows"], timeout=3.0)
    if not out:
        return None
    try:
        data = json.loads(out)
    except json.JSONDecodeError:
        return None
    return data if isinstance(data, dict) else None


def desktop_identities() -> tuple[set[str], set[str]]:
    """Android and game app identities advertised by installed desktop files."""
    android: set[str] = set()
    games: set[str] = set()
    directories = [
        os.path.expanduser("~/.local/share/applications"),
        "/usr/local/share/applications",
        "/usr/share/applications",
    ]
    for directory in directories:
        try:
            entries = os.listdir(directory)
        except OSError:
            continue
        for entry in entries:
            if not entry.endswith(".desktop"):
                continue
            path = os.path.join(directory, entry)
            try:
                with open(path, encoding="utf-8", errors="replace") as handle:
                    text = handle.read()
            except OSError:
                continue
            fields: dict[str, str] = {}
            for line in text.splitlines():
                if line.startswith("[") and fields:
                    break
                if "=" in line:
                    key, value = line.split("=", 1)
                    fields.setdefault(key.strip(), value.strip())
            ids = {entry[: -len(".desktop")]}
            wm_class = fields.get("StartupWMClass")
            if wm_class:
                ids.add(wm_class)
            if "Android application via Droidloom" in fields.get("Comment", ""):
                android.update(ids)
            if "Game" in fields.get("Categories", "").split(";"):
                games.update(ids)
    return android, games


def droidloom_pid(pid: object) -> bool:
    if not isinstance(pid, int) or pid <= 0:
        return False
    try:
        target = os.readlink(f"/proc/{pid}/exe")
    except OSError:
        return False
    # Only the Android presenter hosts Android game windows. droidloom-gui is
    # an ordinary desktop window and must keep the shell's input profile.
    name = os.path.basename(target)
    if name.endswith(" (deleted)"):
        name = name[: -len(" (deleted)")]
    return name == "droidloom-wayland"


def shell_marker() -> str:
    runtime = os.environ.get("XDG_RUNTIME_DIR") or f"/run/user/{os.getuid()}"
    return os.path.join(runtime, "denial-thor-shell-input")


def focused_window(data: dict) -> dict | None:
    for window in data.get("windows", []):
        if isinstance(window, dict) and window.get("focused") and not window.get(
            "minimized"
        ):
            return window
    return None


def is_game_or_android(
    window: dict | None,
    data: dict,
    android_ids: set[str],
    game_ids: set[str],
    prefixes: tuple[str, ...],
) -> bool:
    if window is None:
        return False
    app_id = str(window.get("app_id") or "")
    title = str(window.get("title") or "")
    if droidloom_pid(window.get("pid")):
        return True
    if app_id in android_ids:
        return True
    if any(app_id.startswith(prefix) or title.startswith(prefix) for prefix in prefixes):
        return True
    if app_id in game_ids or any(part in game_ids for part in title.split()):
        return True
    game = data.get("game")
    return isinstance(game, dict) and str(game.get("window")) == str(window.get("id"))


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--once", action="store_true", help="print state and exit")
    ap.add_argument(
        "--print-device",
        action="store_true",
        help="print the selected Thor InputPlumber composite and exit",
    )
    ap.add_argument("--interval", type=float, default=0.35)
    ap.add_argument(
        "--game-app-id",
        action="append",
        default=None,
        help="app_id or title prefix treated as a game (repeatable)",
    )
    ap.add_argument(
        "--shell-profile",
        default=os.path.join(
            config_home(), "inputplumber/profiles/denial.yaml"
        ),
    )
    ap.add_argument(
        "--game-profile",
        default=os.path.join(
            config_home(), "inputplumber/profiles/denial-game.yaml"
        ),
    )
    args = ap.parse_args()

    prefixes = tuple(args.game_app_id or ["Minecraft"])
    if args.print_device:
        device = find_composite_device()
        if not device:
            print("[thor-input] no single Thor controller composite found", file=sys.stderr)
            return 2
        print(device)
        return 0
    device = find_composite_device()
    if not device:
        print("[thor-input] no single Thor controller composite found", file=sys.stderr)
        return 2

    timeout_until = time.monotonic() + 15.0
    initial = denial_windows()
    while initial is None and time.monotonic() < timeout_until:
        time.sleep(0.5)
        initial = denial_windows()
    if initial is None:
        print("[thor-input] denial controls unavailable", file=sys.stderr)
        return 1

    marker = shell_marker()
    android_ids, game_ids = desktop_identities()
    if args.once:
        window = focused_window(initial)
        shell_owns = os.path.exists(marker)
        game = not shell_owns and is_game_or_android(
            window, initial, android_ids, game_ids, prefixes
        )
        print(
            f"[thor-input] focused={window!r} shell_owns={shell_owns} "
            f"-> {'game' if game else 'shell'} "
            f"({args.game_profile if game else args.shell_profile})"
        )
        return 0

    print(
        f"[thor-input] device={device} shell={args.shell_profile} "
        f"game={args.game_profile} marker={marker}",
        flush=True,
    )
    plumber = Plumber(device)
    data = initial
    last_data_at = time.monotonic()
    last_marker = os.path.exists(marker)
    last_checked = 0.0
    applied_desired: str | None = None
    while True:
        now = time.monotonic()
        shell_owns = os.path.exists(marker)
        if shell_owns:
            desired = args.shell_profile
            why = "shell owns input"
        else:
            if last_marker or data is None or now - last_data_at >= 0.25:
                fresh = denial_windows()
                if fresh is not None:
                    data = fresh
                    last_data_at = now
                elif data is None or now - last_data_at > 5.0:
                    print(
                        "[thor-input] denial controls gone",
                        file=sys.stderr,
                        flush=True,
                    )
                    return 1
            window = focused_window(data)
            game = is_game_or_android(
                window, data, android_ids, game_ids, prefixes
            )
            desired = args.game_profile if game else args.shell_profile
            focused = window.get("app_id") if isinstance(window, dict) else None
            why = f"focused={focused!r}"
        last_marker = shell_owns
        # Only ask InputPlumber when the desired profile changed, or once a
        # second to notice a profile another tool loaded behind us.
        if desired != applied_desired or now - last_checked >= 1.0:
            current = plumber.profile_path()
            if current is None:
                time.sleep(0.05)
                continue
            if os.path.realpath(current) != os.path.realpath(desired):
                if plumber.load(desired):
                    print(
                        f"[thor-input] {why} -> "
                        f"{'game' if desired == args.game_profile else 'shell'} "
                        f"({desired})",
                        flush=True,
                    )
                    applied_desired = desired
                else:
                    print(
                        f"[thor-input] failed to load {desired}",
                        file=sys.stderr,
                        flush=True,
                    )
                    applied_desired = None
            else:
                applied_desired = desired
            last_checked = now
        # A shell overlay can open and close faster than a controller tap:
        # poll the marker at 10 ms and only touch denialctl while an app is up.
        time.sleep(0.01)


if __name__ == "__main__":
    sys.exit(main())
