#!/usr/bin/env python3
"""Resolve an available simulator name to a stable UDID.

``xcodebuild`` resolves ``name=...`` against the latest installed runtime, so a
device that only exists on an older runtime (for example, the iPhone 13 mini)
cannot be selected by name alone. Recipes resolve the UDID once and pass it to
both ``xcodebuild`` and ``simctl``.

Prefers a booted match, then the lowest UDID, so a name available on multiple
runtimes resolves deterministically.
"""

from __future__ import annotations

import json
import subprocess
import sys


def main() -> int:
    if len(sys.argv) != 2:
        print("usage: simulator_udid.py DEVICE_NAME", file=sys.stderr)
        return 2

    name = sys.argv[1]
    try:
        output = subprocess.run(
            ["xcrun", "simctl", "list", "devices", "available", "-j"],
            check=True,
            capture_output=True,
            text=True,
        ).stdout
    except (OSError, subprocess.CalledProcessError) as error:
        print(f"Could not list simulators: {error}", file=sys.stderr)
        return 1

    devices = [
        device
        for runtime_devices in json.loads(output)["devices"].values()
        for device in runtime_devices
        if device.get("isAvailable", True) and device.get("name") == name
    ]
    if not devices:
        print(f"No available simulator named {name!r}", file=sys.stderr)
        return 1

    booted = [device for device in devices if device.get("state") == "Booted"]
    matches = booted or sorted(devices, key=lambda device: device["udid"])
    print(matches[0]["udid"])
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
