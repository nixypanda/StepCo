#!/usr/bin/env python3
"""Install and launch the watch app on a physical Apple Watch.

Used by the ``dev-watch-device`` just recipe. ``--find`` prints the UDID of the
paired watch; ``--app`` installs and launches a built app on it.

The Mac reaches the watch over Wi-Fi, and that link often drops while the watch
sleeps, so every device command is retried.
"""

from __future__ import annotations

import argparse
import json
import subprocess
import sys
import tempfile
import time
from pathlib import Path

BUNDLE_ID = "com.nixypanda.StepCo.watchkitapp"
ATTEMPTS = 6
RETRY_DELAY_SECONDS = 10
TIMEOUT_SECONDS = 300
CRASH_CHECK_DELAY_SECONDS = 5


class DeviceError(Exception):
    """The watch could not be found, or a device command kept failing."""


def devicectl_json(*arguments: str) -> dict:
    """Run one devicectl command and return its JSON result."""
    with tempfile.TemporaryDirectory() as directory:
        output = Path(directory) / "result.json"
        process = subprocess.run(
            [
                "xcrun", "devicectl", *arguments,
                "--timeout", str(TIMEOUT_SECONDS),
                "--json-output", str(output),
            ],
            capture_output=True,
            text=True,
        )
        if process.returncode != 0:
            raise DeviceError(process.stderr.strip() or process.stdout.strip())
        return json.loads(output.read_text())["result"]


def with_retries(label: str, *arguments: str) -> dict:
    """Run a devicectl command, retrying while the watch is unreachable."""
    for attempt in range(1, ATTEMPTS + 1):
        print(f"{label} (attempt {attempt}/{ATTEMPTS})", file=sys.stderr)
        try:
            return devicectl_json(*arguments)
        except DeviceError as error:
            failure = error
            if attempt < ATTEMPTS:
                print("Failed; keep the watch awake. Retrying.", file=sys.stderr)
                time.sleep(RETRY_DELAY_SECONDS)
    raise DeviceError(f"{label} failed:\n{failure}")


def find_watch() -> str:
    """Return the UDID of the only paired physical watch."""
    devices = devicectl_json("list", "devices")["devices"]
    watches = [
        device["hardwareProperties"]["udid"]
        for device in devices
        if device.get("hardwareProperties", {}).get("platform") == "watchOS"
        and device["hardwareProperties"].get("reality") == "physical"
        and device.get("connectionProperties", {}).get("pairingState") == "paired"
    ]
    if not watches:
        raise DeviceError(
            "No paired Apple Watch found. Wake the watch near this Mac, on the "
            "same Wi-Fi, and check that Device Hub lists it."
        )
    if len(watches) > 1:
        raise DeviceError(f"Several watches found: {', '.join(watches)}")
    return watches[0]


def install_and_launch(udid: str, app: Path) -> None:
    """Install and launch the app, then check that it did not crash."""
    if not app.is_dir():
        raise DeviceError(f"App not found: {app}")
    with_retries(
        "Installing", "device", "install", "app", "--device", udid, str(app)
    )
    with_retries(
        "Launching", "device", "process", "launch", "--terminate-existing",
        "--device", udid, BUNDLE_ID,
    )
    time.sleep(CRASH_CHECK_DELAY_SECONDS)
    processes = with_retries(
        "Checking", "device", "info", "processes", "--device", udid
    )["runningProcesses"]
    executable = f"/{app.name}/{app.stem}"
    if not any(p.get("executable", "").endswith(executable) for p in processes):
        raise DeviceError("The app quit right after launch.")
    print("StepCo is running on the watch.")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    action = parser.add_mutually_exclusive_group(required=True)
    action.add_argument("--find", action="store_true", help="print the watch UDID")
    action.add_argument("--app", type=Path, help="app bundle to install")
    args = parser.parse_args()
    try:
        udid = find_watch()
        if args.find:
            print(udid)
        else:
            install_and_launch(udid, args.app)
    except DeviceError as error:
        print(f"error: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
