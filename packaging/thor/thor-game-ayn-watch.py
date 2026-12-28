#!/usr/bin/env python3
"""Keep the Denial Game Mode AYN-only InputPlumber profile applied.

Runs from the pocknix game-session target. Loads the profile as soon as the
target starts, then re-applies it if InputPlumber restarts, recreates the
composite, or another session unit loads a different profile.
"""
from __future__ import annotations

import argparse
import os
import re
import subprocess
import sys
import time

SERVICE = "org.shadowblip.InputPlumber"
IFACE = "org.shadowblip.Input.CompositeDevice"
COMPOSITE_RE = re.compile(r"/org/\S*CompositeDevice\d+")
DEFAULT_PROFILE = "/etc/inputplumber/profiles/denial-game-ayn.yaml"


def run(args: list[str], timeout: float = 4.0) -> str | None:
    try:
        result = subprocess.run(
            args,
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            text=True,
            timeout=timeout,
            check=False,
        )
    except (OSError, subprocess.TimeoutExpired):
        return None
    return result.stdout.strip() if result.returncode == 0 else None


def composite_devices() -> list[str]:
    tree = run(["busctl", "--system", "tree", SERVICE])
    if not tree:
        return []
    return sorted(set(COMPOSITE_RE.findall(tree)))


def profile_path(device: str) -> str | None:
    raw = run(
        [
            "busctl",
            "--system",
            "get-property",
            SERVICE,
            device,
            IFACE,
            "ProfilePath",
        ]
    )
    if raw is None:
        return None
    value = raw.strip()
    if value.startswith("s "):
        value = value[2:].strip()
    if len(value) >= 2 and value[0] == value[-1] and value[0] in "\"'":
        value = value[1:-1]
    return value


def apply_profile(device: str, path: str) -> bool:
    return (
        run(
            [
                "busctl",
                "--system",
                "call",
                SERVICE,
                device,
                IFACE,
                "LoadProfilePath",
                "s",
                path,
            ]
        )
        is not None
    )


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument(
        "--profile",
        default=os.environ.get("DENIAL_GAME_AYN_PROFILE") or DEFAULT_PROFILE,
    )
    parser.add_argument("--once", action="store_true")
    args = parser.parse_args()
    wanted = os.path.realpath(args.profile)

    last_error = None
    while True:
        devices = composite_devices()
        if len(devices) == 1:
            device = devices[0]
            current = profile_path(device)
            if current is not None and os.path.realpath(current) != wanted:
                if apply_profile(device, wanted):
                    print(f"[thor-game-ayn] loaded {wanted}", flush=True)
                else:
                    last_error = f"failed to load {wanted} on {device}"
            elif current is None:
                last_error = f"cannot read ProfilePath on {device}"
        elif not devices:
            last_error = "no InputPlumber composite device"
        else:
            last_error = f"multiple InputPlumber composite devices: {devices}"
        if args.once:
            if last_error:
                print(f"[thor-game-ayn] {last_error}", file=sys.stderr)
                return 1
            return 0
        if last_error:
            print(f"[thor-game-ayn] {last_error}", file=sys.stderr, flush=True)
            last_error = None
        time.sleep(0.25)


if __name__ == "__main__":
    raise SystemExit(main())
