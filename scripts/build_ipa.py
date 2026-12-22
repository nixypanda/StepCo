#!/usr/bin/env python3
"""Build the signed Release StepCo IPA for the configured Apple team.

Used by the ``build-frontend-ios-ipa`` just recipe. Every build is archived and
exported with automatic signing for TEAM; there is no unsigned mode.

Apple tools run in a minimal environment so Nix dev-shell SDKROOT/LD_* values
cannot break device builds. Macro validation is skipped because the other
xcodebuild recipes in this repo currently use the same flags.
"""

from __future__ import annotations

import argparse
import os
import plistlib
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PROJECT = ROOT / "StepCo.xcodeproj"
SCHEME = "StepCo"
CONFIGURATION = "Release"
DESTINATION = "generic/platform=iOS"
TEAM = "CR2269QVDK"
BUNDLE_ID = "com.nixypanda.StepCo"

OUTPUT_DIR = ROOT / "build" / "ipa"
DERIVED_DATA = OUTPUT_DIR / "DerivedData"
ARCHIVE = OUTPUT_DIR / "StepCo.xcarchive"
EXPORT_DIR = OUTPUT_DIR / "export"
EXPORT_OPTIONS = OUTPUT_DIR / "ExportOptions.plist"
IPA = OUTPUT_DIR / "StepCo.ipa"
PROFILES_DIR = Path.home() / "Library/Developer/Xcode/UserData/Provisioning Profiles"

DRY_RUN_ENV = "STEPCO_IOS_IPA_DRY_RUN"
DEVELOPER_DIR_ENV = "STEPCO_XCODE_DEVELOPER_DIR"
DEFAULT_EXPORT_METHOD = "debugging"
DEFAULT_DEVELOPER_DIR = "/Applications/Xcode.app/Contents/Developer"
APPLE_PATH = "/usr/bin:/bin:/usr/sbin:/sbin"
XCODEBUILD = "/usr/bin/xcodebuild"

# Signing material must survive the environment reset, but Nix linker/SDK
# variables must not. Match by name so secrets are never logged.
SIGNING_NAME_MARKERS = ("CODE_SIGN", "PROVISIONING_", "KEYCHAIN", "DEVELOPMENT_TEAM")
TRUE_FLAG_VALUES = frozenset({"1", "true", "yes", "on"})


class BuildError(Exception):
    """A build or packaging step could not produce the requested IPA."""


def env_flag_is_true(name: str) -> bool:
    """Return True only for an explicit truthy value of an opt-in env flag."""
    value = os.environ.get(name)
    return value is not None and value.strip().lower() in TRUE_FLAG_VALUES


def developer_dir() -> str:
    """Resolve the one DEVELOPER_DIR every Apple tool call will use."""
    path = os.environ.get(DEVELOPER_DIR_ENV) or DEFAULT_DEVELOPER_DIR
    if not os.path.isdir(path):
        raise BuildError(
            f"Xcode Developer directory not found: {path}\n"
            f"Set {DEVELOPER_DIR_ENV} to a valid Xcode.app/Contents/Developer "
            "directory."
        )
    return path


def is_signing_env_key(key: str) -> bool:
    """Whether an environment variable name carries signing material."""
    return any(marker in key for marker in SIGNING_NAME_MARKERS)


def apple_env(dev_dir: str) -> dict[str, str]:
    """A minimal Apple-tool environment; no Nix/SDK/linker contamination."""
    env = {
        "PATH": APPLE_PATH,
        "HOME": os.environ.get("HOME") or os.path.expanduser("~"),
        "TMPDIR": os.environ.get("TMPDIR") or tempfile.gettempdir(),
        "USER": os.environ.get("USER") or "",
        "LOGNAME": os.environ.get("LOGNAME") or os.environ.get("USER") or "",
        "SHELL": "/bin/sh",
        "TERM": os.environ.get("TERM") or "dumb",
        "DEVELOPER_DIR": dev_dir,
    }
    for key, value in os.environ.items():
        if value and is_signing_env_key(key):
            env[key] = value
    return env


def archive_command() -> list[str]:
    """Archive the Release app for generic iOS devices."""
    return [
        XCODEBUILD,
        "-project", str(PROJECT),
        "-scheme", SCHEME,
        "-configuration", CONFIGURATION,
        "-destination", DESTINATION,
        "-archivePath", str(ARCHIVE),
        "-derivedDataPath", str(DERIVED_DATA),
        "-skipMacroValidation",
        "-skipPackagePluginValidation",
        "-allowProvisioningUpdates",
        "CODE_SIGN_STYLE=Automatic",
        f"DEVELOPMENT_TEAM={TEAM}",
        "archive",
    ]


def export_options(method: str) -> dict[str, object]:
    """The ExportOptions.plist payload for the signed archive."""
    return {
        "method": method,
        "signingStyle": "automatic",
        "teamID": TEAM,
    }


def export_command(options_path: Path) -> list[str]:
    """Export the signed archive into EXPORT_DIR."""
    return [
        XCODEBUILD,
        "-exportArchive",
        "-archivePath", str(ARCHIVE),
        "-exportPath", str(EXPORT_DIR),
        "-exportOptionsPlist", str(options_path),
        "-allowProvisioningUpdates",
    ]


def prepare_output(method: str) -> None:
    """Replace stale generated artifacts without touching derived data."""
    OUTPUT_DIR.mkdir(parents=True, exist_ok=True)
    for path in (ARCHIVE, EXPORT_DIR):
        if path.is_dir():
            shutil.rmtree(path)
        elif path.exists():
            path.unlink()
    if IPA.exists():
        IPA.unlink()
    EXPORT_OPTIONS.write_bytes(plistlib.dumps(export_options(method)))


def is_managed_app_profile(path: Path) -> bool:
    """Whether Xcode created this profile for one of the StepCo targets."""
    decoded = subprocess.run(
        ["/usr/bin/security", "cms", "-D", "-i", str(path)],
        capture_output=True,
    )
    try:
        profile = plistlib.loads(decoded.stdout)
    except (plistlib.InvalidFileException, ValueError):
        return False
    app_id = profile.get("Entitlements", {}).get("application-identifier", "")
    prefix = f"{TEAM}.{BUNDLE_ID}"
    return profile.get("IsXcodeManaged") is True and (
        app_id == prefix or app_id.startswith(f"{prefix}.")
    )


def clear_cached_profiles() -> None:
    """Make the archive step recreate the StepCo provisioning profiles.

    Cached profiles go stale when a device is added to the team. The export
    step then tries to repair them, which fails on Xcode 27.2 with "Unknown
    value: DEVELOPMENT_MANAGED". The archive step recreates missing profiles
    without that error.
    """
    for path in PROFILES_DIR.glob("*.mobileprovision"):
        if is_managed_app_profile(path):
            path.unlink()


def remove_watch_app() -> None:
    """Drop the watch app from the archive; the export step signs what is left.

    Sideloading tools that rename bundle IDs can miss the widget nested inside
    the watch app, and iOS then rejects the install.
    """
    watch_dir = ARCHIVE / "Products" / "Applications" / f"{SCHEME}.app" / "Watch"
    if not watch_dir.is_dir():
        raise BuildError(f"No watch app to remove at {watch_dir}.")
    shutil.rmtree(watch_dir)


def run(command: list[str], dev_dir: str) -> None:
    subprocess.run(command, check=True, env=apple_env(dev_dir))


def finalize_signed_export() -> None:
    """Move xcodebuild's exported IPA to the stable output path."""
    exported = EXPORT_DIR / IPA.name
    if not exported.is_file():
        raise BuildError(
            f"xcodebuild finished without exporting {exported.name} to "
            f"{EXPORT_DIR}."
        )
    shutil.move(exported, IPA)
    shutil.rmtree(EXPORT_DIR, ignore_errors=True)


def verify_ipa() -> None:
    if not IPA.is_file():
        raise BuildError(
            f"Build finished without producing {IPA}. Check the Xcode archive "
            f"at {ARCHIVE}."
        )
    size_mib = IPA.stat().st_size / (1024 * 1024)
    print(f"IPA: {IPA} ({size_mib:.1f} MiB)")


def parse_args(argv: list[str] | None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        prog="build_ipa.py",
        description="Build the signed Release StepCo IPA for real devices.",
    )
    parser.add_argument(
        "--export-method",
        help=f"signed export method (default: {DEFAULT_EXPORT_METHOD})",
    )
    parser.add_argument(
        "--no-watch", action="store_true",
        help="leave out the watch app (for sideloading tools that re-sign)",
    )
    parser.add_argument(
        "--dry-run", action="store_true", help="print commands, run none",
    )
    args = parser.parse_args(argv)
    args.dry_run = args.dry_run or env_flag_is_true(DRY_RUN_ENV)
    return args


def main(argv: list[str] | None = None) -> int:
    args = parse_args(argv)
    export_method = args.export_method or DEFAULT_EXPORT_METHOD
    try:
        dev_dir = developer_dir()
    except BuildError as error:
        print(f"error: {error}", file=sys.stderr)
        return 2

    commands = [archive_command(), export_command(EXPORT_OPTIONS)]
    print(f"Target: {SCHEME} {CONFIGURATION} ({DESTINATION})")
    print(f"Output: {IPA}")
    print(f"DEVELOPER_DIR: {dev_dir}")
    print(f"Signing: automatic (team {TEAM}), export method {export_method}")
    print(f"Watch app: {'left out' if args.no_watch else 'included'}")
    print("Macro validation: skipped (-skipMacroValidation).")

    try:
        if args.dry_run:
            for command in commands:
                print("[dry-run]", " ".join(command))
            return 0
        prepare_output(export_method)
        clear_cached_profiles()
        run(archive_command(), dev_dir)
        if args.no_watch:
            remove_watch_app()
        run(export_command(EXPORT_OPTIONS), dev_dir)
        finalize_signed_export()
        verify_ipa()
    except (BuildError, subprocess.CalledProcessError, OSError) as error:
        print(f"error: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
