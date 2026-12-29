# StepCo

Simple step tracking for iPhone and Apple Watch.

## Showcase

The iPhone screenshots follow your light or dark theme and show demo data.

| Today | Calendar | Settings | Apple Watch |
| :---: | :---: | :---: | :---: |
| <picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/readme/dark/iphone-today.png"><img alt="StepCo on iPhone: today's steps and the last 7 days" src="docs/images/readme/light/iphone-today.png" width="220"></picture> | <picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/readme/dark/iphone-calendar.png"><img alt="StepCo on iPhone: the calendar of days that reached the goal" src="docs/images/readme/light/iphone-calendar.png" width="220"></picture> | <picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/readme/dark/iphone-settings.png"><img alt="StepCo on iPhone: the step target" src="docs/images/readme/light/iphone-settings.png" width="220"></picture> | <img alt="StepCo on Apple Watch: today's steps" src="docs/images/readme/dark/watch-today.png" width="200"> |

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

## README screenshots

```sh
just screenshots
```

This builds both apps and retakes `docs/images/readme/` on temporary simulators,
in light and dark mode.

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
