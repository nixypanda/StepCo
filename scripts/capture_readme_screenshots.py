#!/usr/bin/env python3
"""Capture the README screenshots; run through ``just screenshots``.

Uses temporary simulators, so the ones you work with keep their state. The apps
show their built-in demo data, as they always do in the simulator.
"""

from __future__ import annotations

import argparse
import json
import os
import subprocess
import time
from collections.abc import Iterator
from contextlib import contextmanager
from pathlib import Path

OUTPUT = Path(__file__).resolve().parent.parent / "docs/images/readme"
IOS_BUNDLE_ID = "com.nixypanda.StepCo"
WATCH_BUNDLE_ID = "com.nixypanda.StepCo.watchkitapp"
TABS = ("today", "calendar", "settings")
SETTLE_SECONDS = 6


def simctl(*args: str, env: dict[str, str] | None = None) -> str:
    return subprocess.run(
        ["xcrun", "simctl", *args],
        check=True,
        stdout=subprocess.PIPE,
        text=True,
        env={**os.environ, **(env or {})},
    ).stdout.strip()


def runtime_for(device_type: str) -> str:
    """The newest installed runtime that can run this device type."""
    runtimes = json.loads(simctl("list", "runtimes", "available", "-j"))["runtimes"]
    matches = [
        runtime
        for runtime in runtimes
        if any(t["name"] == device_type for t in runtime["supportedDeviceTypes"])
    ]
    if not matches:
        raise SystemExit(f"No installed runtime supports {device_type}")
    newest = max(matches, key=lambda r: [int(n) for n in r["version"].split(".")])
    return newest["identifier"]


@contextmanager
def temporary_simulator(device_type: str) -> Iterator[str]:
    udid = simctl(
        "create", f"StepCo README {device_type}", device_type, runtime_for(device_type)
    )
    try:
        simctl("bootstatus", udid, "-b")
        # Keeps Ringo from blinking in a screenshot.
        simctl(
            "spawn", udid, "defaults", "write", "com.apple.Accessibility",
            "ReduceMotionEnabled", "-bool", "true",
        )  # fmt: skip
        yield udid
    finally:
        subprocess.run(["xcrun", "simctl", "shutdown", udid], check=False)
        simctl("delete", udid)


def screenshot(udid: str, theme: str, name: str) -> None:
    path = OUTPUT / theme / f"{name}.png"
    path.parent.mkdir(parents=True, exist_ok=True)
    simctl("io", udid, "screenshot", "--mask=ignored", str(path))
    print(path.relative_to(OUTPUT.parents[2]))


def capture_iphone(app: str) -> None:
    with temporary_simulator("iPhone 13 mini") as udid:
        simctl("install", udid, app)
        simctl(
            "status_bar", udid, "override", "--time", "9:41",
            "--batteryState", "discharging", "--batteryLevel", "100",
            "--wifiBars", "3", "--cellularBars", "4",
        )  # fmt: skip
        for theme in ("light", "dark"):
            simctl("ui", udid, "appearance", theme)
            for tab in TABS:
                simctl(
                    "launch", "--terminate-running-process", udid, IOS_BUNDLE_ID,
                    env={"SIMCTL_CHILD_STEPCO_TAB": tab},
                )  # fmt: skip
                time.sleep(SETTLE_SECONDS)
                screenshot(udid, theme, f"iphone-{tab}")


def capture_watch(app: str) -> None:
    with temporary_simulator("Apple Watch Series 11 (46mm)") as udid:
        simctl("install", udid, app)
        simctl("launch", udid, WATCH_BUNDLE_ID)
        time.sleep(SETTLE_SECONDS * 2)
        # watchOS has no light appearance, so both README themes share this one.
        screenshot(udid, "dark", "watch-today")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--ios-app", required=True)
    parser.add_argument("--watch-app", required=True)
    args = parser.parse_args()
    capture_iphone(args.ios_app)
    capture_watch(args.watch_app)


if __name__ == "__main__":
    main()
