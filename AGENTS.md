# StepCo Agent Notes

## Project Shape

This repo uses XcodeGen as the source of truth for the Xcode project.

- Edit `project.yml` for targets, schemes, Info.plist keys, capabilities, and build settings.
- Regenerate `StepCo.xcodeproj` with `nix run nixpkgs#just -- generate`.
- Do not hand-edit generated project files unless explicitly asked.

Targets:

- `StepCo`: iOS app
- `StepCoTests`: iOS XCTest unit-test bundle
- `StepCoWidget`: iOS WidgetKit extension
- `StepCoWatch`: watchOS app
- `StepCoWatchWidget`: watchOS WidgetKit complication/widget

Source layout:

- `StepCo/App`: iOS SwiftUI app views and app entry point
- `StepCo/WatchApp`: watchOS SwiftUI app views and app entry point
- `StepCo/Shared`: shared app/watch/widget model, settings history, HealthKit, tint, and cache code
- `StepCo/Shared/Features`: TCA reducers
- `StepCo/Shared/Clients`: TCA dependency clients
- `StepCoWidget`: iOS WidgetKit widget
- `StepCoWatchWidget`: watchOS WidgetKit widget/complication
- `StepCoTests`: XCTest + TCA `TestStore` coverage for shared behavior

Architecture:

- The app uses The Composable Architecture (TCA 1.26.2). One `AppFeature` reducer is shared by the iOS app and the watch app, and composes `SettingsFeature` and `StepsFeature`.
- Views receive a `StoreOf<...>` (scoped for child views), read state through the store, and send actions to it. Reducers own all state changes and effects.
- Side effects go through `@Dependency` clients: `\.stepData`, `\.settingsStorage`, `\.snapshotCache`, `\.settingsSync`. Each client is a struct of `@Sendable` closures conforming to `DependencyKey`, with live and preview values.
- `StepCo/Shared/Settings.swift` holds pure settings-history logic (`StepSettingsHistory`); it is shared with the widgets.
- Files compiled into the widget targets must NOT import TCA: `StepCo/Shared/Models.swift`, `Settings.swift`, `StepData.swift`, `Cache.swift`. Keep them TCA-free and compiling standalone with only each other.
- Swift language mode is 5.9.

## Commands

Use `just` through Nix in this repo:

```sh
nix run nixpkgs#just -- --list
nix run nixpkgs#just -- generate
nix run nixpkgs#just -- test
nix run nixpkgs#just -- test-ios-unit
nix run nixpkgs#just -- build
nix run nixpkgs#just -- build-ios-ipa
nix run nixpkgs#just -- dev-ios
nix run nixpkgs#just -- dev-watch
nix run nixpkgs#just -- dev-watch-device
nix run nixpkgs#just -- dev-paired
```

Recipes defined in the current `justfile`:

- `default`
- `generate`
- `build`
- `build-ios`
- `build-watch`
- `build-ios-ipa`
- `test`
- `test-ios-unit`
- `dev-ios`
- `dev-watch`
- `dev-watch-device`
- `dev-paired`
- `format`
- `format-swift`
- `check-swift-format`
- `check`

`just test` runs `test-ios-unit` and then `build` (unit tests plus the full simulator build).
`dev-ios` builds, installs, and launches the iOS app on `iPhone 13 mini`, the only iPhone simulator this project targets.
`dev-watch` expects a simulator named `Apple Watch Series 11 (46mm)`.
`dev-paired` pairs/boots both named simulators and installs both the iOS app and watch app.

## Build Notes

The iOS build uses the generated `StepCo` scheme and builds into `.build/DerivedData`.

The justfile resolves simulator names to UDIDs with `scripts/simulator_udid.py`. `xcodebuild` resolves `name=` against the latest installed runtime, and the iPhone 13 mini only exists on an older runtime, so name-only destinations fail. Pass the resolved ID to both `xcodebuild` and `simctl`.

All `xcodebuild` calls pass `-skipMacroValidation -skipPackagePluginValidation` so TCA's macros and package plugins load without interactive validation.

The watch build uses the `StepCoWatch` scheme with a generic destination (no simulator device needed) and its OWN derived-data folder:

```sh
xcodebuild build -project StepCo.xcodeproj -scheme StepCoWatch -configuration Debug -destination "generic/platform=watchOS Simulator" -derivedDataPath .build/DerivedDataWatch -skipMacroValidation -skipPackagePluginValidation
```

Never share a derived-data folder between the iOS `StepCo` scheme (build/test) and a standalone `StepCoWatch` scheme build. Mixing them leaves TCA's watchOS dynamic product in a state that fails to link (`Undefined symbols ... PerceptionCore`) on the next iOS test run. If you ever hit that error, delete the derived-data folder.

Do not use `-target ... -sdk watchsimulator`: target-based builds do not resolve Swift package dependencies (TCA), so they fail with `Unable to resolve module dependency`.

`dev-watch` installs from `.build/DerivedDataWatch/Build/Products/Debug-watchsimulator/StepCoWatch.app`. `dev-paired` installs the watch app from `.build/DerivedData/Build/Products/Debug-watchsimulator/StepCoWatch.app` (built as a dependency of the iOS scheme), so keep it aligned with the iOS scheme build output.

`build-ios-ipa` archives and exports a signed Release `.ipa` to `.build/ipa/StepCo.ipa` using automatic signing for team `CR2269QVDK`. It uses its own `.build/ipa/DerivedData` folder. The script first clears StepCo's cached Xcode-managed provisioning profiles, because the export step cannot repair profiles that predate a newly registered device (`Unknown value: DEVELOPMENT_MANAGED`).

`dev-watch-device` builds into `.build/DerivedDataWatchDevice`, then installs and launches on the paired physical Apple Watch with retries (`scripts/install_watch.py`).

`StepCoWatch` sets `LD_RUNPATH_SEARCH_PATHS` to include `@executable_path/Frameworks`. Without it the app crashes at launch on watchOS versions before 26, which need the embedded `libswiftCompatibilitySpan.dylib`.

## Swift Package Linking

TCA is linked dynamically. Any module that app/test code references directly (not only through `import ComposableArchitecture`) must be declared as its own package product in `project.yml`, or the link step fails with `symbol(s) not found` once the test bundle is built. Currently declared for `StepCo`, `StepCoWatch` and `StepCoTests`: `ComposableArchitecture`, `Dependencies`, `DependenciesMacros`, `ConcurrencyExtras`, `CasePaths` (and `IssueReporting` for the two app targets, used by `isTesting`). Versions are pinned with `exactVersion` to match the resolved set.

## Important Plist/Manifest Details

XcodeGen regenerates Info.plists. Required keys must live in `project.yml`, not only in the plist files.

Watch app install requires:

- `WKApplication: true`
- `WKCompanionAppBundleIdentifier: com.nixypanda.StepCo`

Widget install requires:

- `NSExtension.NSExtensionPointIdentifier: com.apple.widgetkit-extension`

HealthKit usage strings also live in `project.yml`.

## Product Decisions

- Dashboard uses a horizontal `ProgressView`, not the large circular mockup ring.
- UI should stay close to native SwiftUI defaults: `TabView`, `NavigationStack`, `Form`, `ScrollView`, `ProgressView`, `Gauge`, system colors/icons.
- Distance is kilometers only.
- Color logic:
  - `< half goal`: red
  - `>= half goal && < goal`: orange
  - `>= goal`: green

## Current Data Model

HealthKit is used for:

- `stepCount`
- `distanceWalkingRunning`

`StepDataClient` wraps HealthKit on device and `DemoStepDataService` on simulator.

Settings are historical. Changing target steps applies from today forward; past days use the settings snapshot active on that day.

Widgets read the latest cached `CachedStepSnapshot` from app group `group.com.nixypanda.StepCo`.
GatePass re-signing renames that group to `group.com.nixypanda.StepCo.<TEAM>`, so `AppGroup` in `Cache.swift` resolves the name at runtime. Never hardcode the group name in Swift code. GatePass installs also need an IPA built with `build-ios-ipa --no-watch`.
Widget reloads are throttled during live updates with a 60-second interval unless a refresh forces a reload.

## Known Caveats

`just test` runs the `StepCoTests` XCTest bundle and then the full simulator build.

`just test-ios-unit` runs the `StepCoTests` XCTest bundle through `xcodebuild test` on the `StepCo` scheme.

App group and HealthKit capabilities are declared in entitlements, but a real device/App Store build will still need the proper Apple developer team/capability setup.
