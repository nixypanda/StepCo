# StepCo

Simple step tracking for iPhone and Apple Watch.

## What is here

- iOS app with Today, Calendar, and Settings.
- HealthKit-backed step count and walking/running distance.
- Distance is displayed in kilometers only.
- Historical target-step settings.
- iOS WidgetKit widget using the latest cached step snapshot.
- watchOS app with circular and inline complications.

## Generate the Xcode project

Enter the dev shell with `nix develop` (or allow direnv); every `just` command
below runs inside it. This repository includes an XcodeGen manifest:

```sh
just generate
```

Edit `project.yml`, not the generated project.

`project.yml` also sets the signing team, HealthKit and the App Group. To build
under another Apple account, change `DEVELOPMENT_TEAM` and the bundle ids there.

The iOS recipes use the `iPhone 13 mini` simulator; the watch recipes use
`Apple Watch Series 11 (46mm)`.

## Signed IPA

Build the signed Release `.ipa` for real devices with:

```sh
just build-frontend-ios-ipa
```

The default export method is `debugging`. Use
`build-frontend-ios-ipa --export-method release-testing` for ad-hoc/registered-device
distribution, or `--dry-run` to inspect the commands without building. Output
is written to `build/ipa/StepCo.ipa`.

### Install with GatePass

```sh
just build-frontend-ios-ipa --no-watch
```

Drop the IPA into GatePass, which then renews the app automatically. `--no-watch`
leaves out the watch app: GatePass renames bundle IDs but misses the watch widget,
and iOS rejects the install with `AppexBundleIDNotPrefixed`.

## Run on a real Apple Watch

```sh
just dev-watch-device
```

The watch must be paired in Device Hub with Developer Mode on. Keep it awake, near
the Mac, and on the same Wi-Fi. If it keeps failing to connect, turn off Bluetooth
in the iPhone's Settings during the install.
