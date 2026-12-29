# StepCo Agent Notes

## Project Shape

This repo uses XcodeGen as the source of truth for the Xcode project.

- Edit `project.yml` for targets, schemes, Info.plist keys, capabilities, and build settings.
- Regenerate `StepCo.xcodeproj` with `just generate`.
- Do not hand-edit generated project files unless explicitly asked.

Targets:

- `StepCo`: iOS app
- `StepCoTests`: iOS Swift Testing unit-test bundle
- `StepCoWidget`: iOS WidgetKit extension
- `StepCoWatch`: watchOS app
- `StepCoWatchWidget`: watchOS WidgetKit complication/widget

Source layout:

- `StepCo/App`: iOS SwiftUI app views and app entry point
- `StepCo/WatchApp`: watchOS SwiftUI app views and app entry point
- `StepCo/Core`: pure domain model (goal history, daily activity, projections, typed errors); compiled into the app, watch, and widget targets
- `StepCo/Application/Ports`: port protocols (`ActivitySource`, `GoalHistoryRepository`, `GoalSyncSource`, `WidgetSnapshotStoring`, `CelebrationStoring`)
- `StepCo/Application/Clients`: TCA `@DependencyClient` adapters over the ports (`\.activity`, `\.settingsStorage`, `\.settingsSync`, `\.snapshotCache`, `\.celebration`)
- `StepCo/Application/Features`: TCA reducers (`AppFeature`, `SettingsFeature`, `StepsFeature`)
- `StepCo/Infrastructure`: concrete adapters (HealthKit/demo activity sources, `UserDefaults` goal repository + codec, WatchConnectivity sync, app-group widget snapshot store, last-celebrated-day store, demo samples)
- `StepCo/Presentation`: formatting, the Co family palette (`FamilyPalette`), the family scales (`Spacing`, `CornerRadius`, `Motion`), numerals, card style and the Ringo mascot (`Ringo/`), shared by app/watch/widgets
- `StepCoWidget`: iOS WidgetKit widget
- `StepCoWatchWidget`: watchOS WidgetKit widget/complication
- `StepCoTests`: Swift Testing + TCA `TestStore` coverage for shared behavior; support helpers report failures through IssueReporting `reportIssue`, and suites run in parallel by default (`SettingsViewTests` is `.serialized` because it hosts a real `UIWindow`)

Architecture:

- Layering: `Core` (pure domain, Foundation only — no SwiftUI/TCA/HealthKit/WatchConnectivity/UserDefaults); `Application` (ports, clients, features) and `Infrastructure` (concrete adapters, must not import TCA) depend on Core; `Presentation` (formatting/colors) depends on Core only; app/watch views and widgets sit on top. Infrastructure implements the Application ports; Clients adapt ports to TCA dependencies.
- The app uses The Composable Architecture (TCA 1.26.2). One `AppFeature` reducer is shared by the iOS app and the watch app, and composes `SettingsFeature` and `StepsFeature`.
- Views receive a `StoreOf<...>` (scoped for child views), read state through the store, and send actions to it. Reducers own all state changes and effects; views do not call `Date()`/`Calendar.current` for goal or period computation (they use `SettingsFeature.State.currentTargetSteps` / `displayPeriods()`).
- Side effects go through `@Dependency` clients: `\.activity`, `\.settingsStorage`, `\.settingsSync`, `\.snapshotCache`, `\.celebration`. Each client is a struct of `@Sendable` closures conforming to `DependencyKey`, with live and preview values.
- Composition-root seeding: both `@main` apps seed `SettingsFeature.State` and `StepsFeature.State` from `UserDefaultsGoalRepository.live.loadOrSeed()` at launch (capturing one `now` in `makeStore()`), so `currentGoal`/`today` are correct before the first `task`; the reducer still reloads via `\.settingsStorage` on `task` and recomputes with `@Dependency(\.date.now)`/`\.calendar` thereafter. State inits take explicit seeded values (no wall-clock reads).
- Core APIs default calendar params to `.current` for shell/preview callers; Application reducers must pass injected calendar (they do).
- Goal saves, watch publishes and widget snapshot saves run inside the reducer, not in effects: effects run in any order, and the last save has to win.
- One refresh runs at a time. Health changes during it set `needsAnotherRefresh`; Refresh, and after the first load also `.timeChanged` and reopening, replace it. `.summariesLoaded` carries `asOf`, the day it was asked on, so a day that ended during the fetch isn't taken for today, and days from another time zone are never kept.
- Goal changes re-enrich without refetch: `SettingsFeature` forwards `historyChanged` to `StepsFeature`, which re-applies `GoalHistory` to retained `RawDailyActivity` via `GoalApplicator.enrich` and saves a fresh widget snapshot; there is no HealthKit refetch on goal change.
- Widget targets compile only: their own source dir, `StepCo/Core`, `StepCo/Presentation`, and explicitly `StepCo/Infrastructure/WidgetSnapshotStore.swift`, `AppGroupProvider.swift`, `DemoSample.swift`. They must NOT import TCA (nor pull in Application/Infrastructure files beyond those three).
- Swift language mode is 5.9.

## Commands

Enter `nix develop` once (or allow direnv), then run:

```sh
just --list
just generate
just test
just test-ios-scripts
just test-frontend-ios
just build
just build-frontend-ios-ipa
just dev-frontend-ios
just dev-watch
just dev-watch-device
just dev-paired
```

`just test` runs `test-ios-scripts` (source checks for the design scales), `test-frontend-ios` and then `build` (unit tests plus the full simulator build).
`dev-frontend-ios` builds, installs, and launches the iOS app on `iPhone 13 mini`, the only iPhone simulator this project targets.
`dev-watch` expects a simulator named `Apple Watch Series 11 (46mm)`.
`dev-paired` pairs/boots both named simulators and installs both the iOS app and watch app.

## Build Notes

The iOS build uses the generated `StepCo` scheme and builds into `build/dev`.

The justfile resolves simulator names to UDIDs with `scripts/simulator_udid.py`. `xcodebuild` resolves `name=` against the latest installed runtime, and the iPhone 13 mini only exists on an older runtime, so name-only destinations fail. Pass the resolved ID to both `xcodebuild` and `simctl`.

All `xcodebuild` calls pass `-skipMacroValidation -skipPackagePluginValidation` so TCA's macros and package plugins load without interactive validation.

The watch build uses the `StepCoWatch` scheme with a generic destination (no simulator device needed) and its OWN derived-data folder:

```sh
xcodebuild build -project StepCo.xcodeproj -scheme StepCoWatch -configuration Debug -destination "generic/platform=watchOS Simulator" -derivedDataPath build/dev-watch -skipMacroValidation -skipPackagePluginValidation
```

Never share a derived-data folder between the iOS `StepCo` scheme (build/test) and a standalone `StepCoWatch` scheme build. Mixing them leaves TCA's watchOS dynamic product in a state that fails to link (`Undefined symbols ... PerceptionCore`) on the next iOS test run. If you ever hit that error, delete the derived-data folder.

Do not use `-target ... -sdk watchsimulator`: target-based builds do not resolve Swift package dependencies (TCA), so they fail with `Unable to resolve module dependency`.

`dev-watch` installs from `build/dev-watch/Build/Products/Debug-watchsimulator/StepCoWatch.app`. `dev-paired` installs the watch app from `build/dev/Build/Products/Debug-watchsimulator/StepCoWatch.app` (built as a dependency of the iOS scheme), so keep it aligned with the iOS scheme build output.

`build-frontend-ios-ipa` archives and exports a signed Release `.ipa` to `build/ipa/StepCo.ipa` using automatic signing for team `CR2269QVDK`. It uses its own `build/ipa/DerivedData` folder. The script first clears StepCo's cached Xcode-managed provisioning profiles, because the export step cannot repair profiles that predate a newly registered device (`Unknown value: DEVELOPMENT_MANAGED`).

`dev-watch-device` builds into `build/dev-watch-device`, then installs and launches on the paired physical Apple Watch with retries (`scripts/install_watch.py`).

`StepCoWatch` sets `LD_RUNPATH_SEARCH_PATHS` to include `@executable_path/Frameworks`. Without it the app crashes at launch on watchOS versions before 26, which need the embedded `libswiftCompatibilitySpan.dylib`.

## Swift Package Linking

TCA is linked dynamically. Any module that app/test code references directly (not only through `import ComposableArchitecture`) must be declared as its own package product in `project.yml`, or the link step fails with `symbol(s) not found` once the test bundle is built. Currently declared for `StepCo`, `StepCoWatch` and `StepCoTests`: `ComposableArchitecture`, `Dependencies`, `DependenciesMacros`, `ConcurrencyExtras`, `CasePaths`, `IssueReporting` (used by `isTesting` in the two app targets and by test support helpers calling `reportIssue` in `StepCoTests`). Versions are pinned with `exactVersion` to match the resolved set.

## Important Plist/Manifest Details

XcodeGen regenerates Info.plists. Required keys must live in `project.yml`, not only in the plist files.

Watch app install requires:

- `WKApplication: true`
- `WKCompanionAppBundleIdentifier: com.nixypanda.StepCo`

Widget install requires:

- `NSExtension.NSExtensionPointIdentifier: com.apple.widgetkit-extension`

HealthKit usage strings also live in `project.yml`.

## Product Decisions

- Visual design follows the Co family docs in the sibling `../co-design/` repo (`design-spec.md`, `ringo-spec.md`). From a worktree use `/Users/nixypanda/Documents/wellbeing/co-design`; it is not on GitHub, so if it is missing, stop and ask. The points below are StepCo's own decisions and win where they differ.
- Progress is shown by Ringo, whose ring is the progress bar (`RingoView(fraction:size:)`). There is no separate bar or percentage. Show one Ringo per screen.
- Ringo's mood comes from the uncapped goal fraction (`RingoMood`): `< 25%` lazy (the family nap, on his beanbag), `< 60%` somewhat active, `< 100%` active, `< 150%` going strong, otherwise overboard. Going overboard is still praise. Every step past 100% shows as a darker second lap.
- Use `cardBackground()` (16pt corners) on `familyBackground()`; colors come from `FamilyPalette`, `GoalLevel` and `RingoPalette`, never literals in views or system red/orange/green. They are code constants because the widget targets have no asset catalog.
- Calendar days are plain numbers with a 6pt level-colored dot. Tapping a day shows its steps in the line under the month title (three lines at accessibility text sizes); month cards keep a faint level tint via `cardBackground(tint:)`.
- Ringo's plate and the iOS widgets follow the system appearance (dark plate `#232A26`, same as CalCo). His face stays a light disc; the "zzz", plug and cable get lighter in dark mode.
- iOS widgets lead with the number. Small shows Ringo; medium adds the last 7 days. With no snapshot he has the `signedOut` face, not the nap. A snapshot from an earlier day shows "No steps yet today" and keeps the past days; `WidgetSchedule` adds a midnight entry for this. The circular watch complication is Ringo's face and ring only; the inline one is text. When the system removes a widget's background (StandBy), it uses the dark palette even in light mode.
- Reaching the goal celebrates once per day, when Today is visible. The day is recorded through `\.celebration` only after the animation has played.
- Errors use a full Ringo state only when nothing has loaded; after that a failed refresh shows a small notice and keeps the steps. Failing to load older months is separate (`historyError`) and shows only in Calendar.
- `.becameActive` refreshes when the app is reopened on a new day, after an error or a failed subscription, during a refresh, or while the Health access hint shows. `.timeChanged` (new day or time zone while open) refreshes too. Neither does anything during the first load; that one can be retried with Refresh, or on the watch with a button shown after 10 seconds.
- Today's steps are unknown until a refresh asked on that day succeeds (`isTodayKnown`). Then show "–", never 0, and don't save a widget snapshot.
- HealthKit doesn't say when reading was denied, so an all-zero history shows a hint to check Health access (`mayLackHealthAccess`).
- UI should stay close to native SwiftUI defaults: `TabView`, `NavigationStack`, `Form`, `ScrollView`, `ProgressView`, `Gauge`, system colors/icons.
- Distance is kilometers only.
- Initial loads show gray redacted skeleton cards (Today, Last 7 days, Calendar months; the watch shows a loading Ringo instead) gated on `StepsFeature.State.showsActivityPlaceholder` (`lastUpdated == nil && error == nil`); refreshes never show skeletons; Calendar shows one skeleton month while paging older history.
- Color logic:
  - `< half goal`: `levelLow` (red)
  - `>= half goal && < goal`: `levelMid` (orange)
  - `>= goal`: `levelMet` (green)
  - Text uses `GoalLevel.textColor(scheme:)`, which has enough contrast to read

## Current Data Model

HealthKit is used for:

- `stepCount`
- `distanceWalkingRunning`

`ActivityClient` (live via `ActivitySourceFactory`) wraps `HealthKitActivitySource` on device and `DemoActivitySource` on simulator; both return `RawDailyActivity` and `GoalApplicator` enriches them with the `GoalHistory` goal active on each day. Errors reach state as typed `StepTrackingError` (`healthDataUnavailable` / `authorizationDenied` / `unknown(String)`), displayed via `StepTrackingError.displayMessage`.

Settings are historical (`GoalHistory` of `GoalSnapshot`s in Core). Changing target steps applies from today forward via `GoalHistory.updating(goal:now:calendar:)`; past days use the goal snapshot active on that day. Goal dates are `GoalDay`s (Gregorian year-month-day), so they stay put across time zones; never store them as instants. Setting a goal drops later-dated entries and adds nothing when it equals the previous goal. Persistence is `UserDefaultsGoalRepository` + `GoalHistoryCodec` (legacy `[{effectiveDate, targetSteps}]` payloads still decode as a fallback; both formats also carry the old `effectiveDate` for older app versions, and invalid entries are skipped after a backup under `settingsHistory.unreadable`); watch sync carries the same `GoalHistory` via `WatchConnectivityGoalSync` (`GoalSyncEvent.received`/`activated`).

Widgets read the latest cached `CachedStepSnapshot` (today plus `recentDays`, up to 7 days ending today; with a legacy-shape decode fallback in `WidgetSnapshotStore`) from app group `group.com.nixypanda.StepCo`.
GatePass re-signing renames that group to `group.com.nixypanda.StepCo.<TEAM>`, so `AppGroup` (Core) resolved through `AppGroupProvider` at access time resolves the name at runtime. Never hardcode the group name in Swift code. GatePass installs also need an IPA built with `build-frontend-ios-ipa --no-watch`.
Widget reloads are throttled during live updates with a 60-second interval (`WidgetReloadPolicy`) unless a refresh forces a reload. A throttled reload runs when the interval ends or the app goes to the background, and nothing is throttled in the background.

## Known Caveats

App group and HealthKit capabilities are declared in entitlements, but a real device/App Store build will still need the proper Apple developer team/capability setup.
