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

After generating, open `StepCo.xcodeproj`, set your development team, and enable these capabilities for the matching bundle identifiers:

- HealthKit for `StepCo` and `StepCoWatch`
- App Groups using `group.com.nixypanda.StepCo` for all targets

The current folder did not have an Xcode project or project generator installed, so the source tree and manifest are checked in directly.
