# StepCo

Simple step tracking for iPhone and Apple Watch.

## What is here

- iOS app with Dashboard, Calendar, and Settings.
- HealthKit-backed step count and walking/running distance.
- Distance is displayed in kilometers only.
- Historical target-step settings.
- iOS WidgetKit widget using the latest cached step snapshot.
- watchOS app and accessory circular WidgetKit complication.

## Generate the Xcode project

This repository includes an XcodeGen manifest:

```sh
nix run nixpkgs#just -- generate
```

The iOS recipes use the `iPhone 13 mini` simulator; the watch recipes use
`Apple Watch Series 11 (46mm)`.

## Signed IPA

Build the signed Release `.ipa` for real devices with:

```sh
nix run nixpkgs#just -- build-ios-ipa
```

The default export method is `debugging`. Use
`build-ios-ipa --export-method release-testing` for ad-hoc/registered-device
distribution, or `--dry-run` to inspect the commands without building. Output
is written to `.build/ipa/StepCo.ipa`.

### Install with GatePass

```sh
nix run nixpkgs#just -- build-ios-ipa --no-watch
```

Drop the IPA into GatePass, which then renews the app automatically. `--no-watch`
leaves out the watch app: GatePass renames bundle IDs but misses the watch widget,
and iOS rejects the install with `AppexBundleIDNotPrefixed`.

## Run on a real Apple Watch

```sh
nix run nixpkgs#just -- dev-watch-device
```

The watch must be paired in Device Hub with Developer Mode on. Keep it awake, near
the Mac, and on the same Wi-Fi. If it keeps failing to connect, turn off Bluetooth
in the iPhone's Settings during the install.

After generating, open `StepCo.xcodeproj`, set your development team, and enable these capabilities for the matching bundle identifiers:

- HealthKit for `StepCo` and `StepCoWatch`
- App Groups using `group.com.nixypanda.StepCo` for all targets

The Xcode project is generated from `project.yml` with XcodeGen (`nix run nixpkgs#just -- generate`); edit `project.yml`, not the generated project.
