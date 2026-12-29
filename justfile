# StepCo — Command runner
#
# Enter `nix develop` once, then run `just <command>`. CalCo's and StretchCo's
# justfiles share the section and iOS recipe names; keep them in step.

set shell := ["bash", "-euo", "pipefail", "-c"]

project := "StepCo.xcodeproj"
ios_scheme := "StepCo"
watch_scheme := "StepCoWatch"
ios_derived_data := "build/dev"
watch_derived_data := "build/dev-watch"
watch_device_derived_data := "build/dev-watch-device"
developer_dir := `xcode-select -p`
# Listed because swift-format would otherwise recurse into package checkouts in build/.
swift_sources := "StepCo StepCoTests StepCoWatchWidget StepCoWidget"
# Trim xcodebuild's log spam down to warnings, errors, tests, and a summary.
beautify := "xcbeautify --quiet --is-ci --disable-logging"

# Resolve simulators to UDIDs: xcodebuild resolves name=... against the latest
# runtime, and the iPhone 13 mini only exists on an older runtime.
# iPhone 13 mini is the only iPhone simulator this project uses.
ios_simulator_id := `python3 scripts/simulator_udid.py "iPhone 13 mini"`
watch_simulator_id := `python3 scripts/simulator_udid.py "Apple Watch Series 11 (46mm)"`

# --- Everything ---

default:
    @just --list

# Enter the reproducible development environment.
shell:
    nix develop

# Build the iOS app and the watch app.
build: build-frontend-ios build-watch

# Run the design-system source checks and unit tests, then build all targets.
test: test-ios-scripts test-frontend-ios build

# Format all Swift sources in place.
format: format-frontend-ios

# Check formatting and run the full test suite.
check: check-frontend-ios-format test

# --- Native frontend ---

# Regenerate StepCo.xcodeproj from project.yml.
generate:
    xcodegen generate

# Build, install, and launch the iOS app on the iPhone mini.
dev-frontend-ios: build-frontend-ios
    xcrun simctl bootstatus "{{ios_simulator_id}}" -b
    just open-simulator
    xcrun simctl install "{{ios_simulator_id}}" "{{ios_derived_data}}/Build/Products/Debug-iphonesimulator/StepCo.app"
    xcrun simctl launch "{{ios_simulator_id}}" com.nixypanda.StepCo

# Build the iOS app for the iPhone mini simulator.
build-frontend-ios:
    xcodebuild build \
      -project "{{project}}" \
      -scheme "{{ios_scheme}}" \
      -configuration Debug \
      -destination "platform=iOS Simulator,id={{ios_simulator_id}}" \
      -derivedDataPath "{{ios_derived_data}}" \
      -skipMacroValidation \
      -skipPackagePluginValidation \
      | {{beautify}}

# Build the signed Release .ipa for real devices (team CR2269QVDK).
[positional-arguments]
build-frontend-ios-ipa *ARGS:
    python3 scripts/build_ipa.py "$@"

# Run the design-system source checks (no Xcode needed).
test-ios-scripts:
    python3 -m unittest discover -s scripts -p 'test_*.py' -v

# Run StepCoTests on the iPhone mini. Extra xcodebuild flags pass through.
test-frontend-ios *ARGS:
    xcodebuild test \
      -project "{{project}}" \
      -scheme "{{ios_scheme}}" \
      -configuration Debug \
      -destination "platform=iOS Simulator,id={{ios_simulator_id}}" \
      -derivedDataPath "{{ios_derived_data}}" \
      -skipMacroValidation \
      -skipPackagePluginValidation \
      {{ARGS}} \
      | {{beautify}}

# Format all Swift sources in place.
format-frontend-ios:
    swift-format format \
      --configuration .swift-format.json \
      --in-place \
      --recursive \
      {{swift_sources}}

# Check Swift formatting without changing files.
check-frontend-ios-format:
    swift-format lint \
      --configuration .swift-format.json \
      --recursive \
      --strict \
      {{swift_sources}}

# Open the simulator UI, using DeviceHub on Xcode 27+ and Simulator on older Xcode.
[private]
open-simulator:
    #!/usr/bin/env bash
    set -euo pipefail
    app="{{developer_dir}}/../Applications/DeviceHub.app"
    if [ -d "$app" ]; then
        open "$app"
    else
        open -a Simulator
    fi

# Retake the README's iPhone and Apple Watch screenshots on temporary simulators.
screenshots: build-frontend-ios build-watch
    python3 scripts/capture_readme_screenshots.py \
      --ios-app "{{ios_derived_data}}/Build/Products/Debug-iphonesimulator/StepCo.app" \
      --watch-app "{{watch_derived_data}}/Build/Products/Debug-watchsimulator/StepCoWatch.app"

# --- Watch ---

# Build, install, and launch the watch app.
dev-watch: build-watch
    xcrun simctl bootstatus "{{watch_simulator_id}}" -b
    just open-simulator
    xcrun simctl install "{{watch_simulator_id}}" "{{watch_derived_data}}/Build/Products/Debug-watchsimulator/StepCoWatch.app"
    xcrun simctl launch "{{watch_simulator_id}}" com.nixypanda.StepCo.watchkitapp

# Build, install, and launch the watch app on a paired physical Apple Watch.
dev-watch-device:
    #!/usr/bin/env bash
    set -euo pipefail
    python3 scripts/install_watch.py --find
    # The generic destination keeps the build independent of the Wi-Fi link.
    xcodebuild build \
      -project "{{project}}" \
      -scheme "{{watch_scheme}}" \
      -configuration Debug \
      -destination "generic/platform=watchOS" \
      -derivedDataPath "{{watch_device_derived_data}}" \
      -skipMacroValidation \
      -skipPackagePluginValidation \
      -allowProvisioningUpdates \
      | {{beautify}}
    python3 scripts/install_watch.py --app "{{watch_device_derived_data}}/Build/Products/Debug-watchos/StepCoWatch.app"

# Pair, boot, install, and launch the iPhone mini and watch.
dev-paired: build-frontend-ios
    xcrun simctl pair "{{watch_simulator_id}}" "{{ios_simulator_id}}" > /dev/null || true
    xcrun simctl bootstatus "{{ios_simulator_id}}" -b
    xcrun simctl bootstatus "{{watch_simulator_id}}" -b
    just open-simulator
    xcrun simctl install "{{ios_simulator_id}}" "{{ios_derived_data}}/Build/Products/Debug-iphonesimulator/StepCo.app"
    xcrun simctl install "{{watch_simulator_id}}" "{{ios_derived_data}}/Build/Products/Debug-watchsimulator/StepCoWatch.app"
    xcrun simctl launch "{{ios_simulator_id}}" com.nixypanda.StepCo
    xcrun simctl launch "{{watch_simulator_id}}" com.nixypanda.StepCo.watchkitapp

# Build the watch app for the watchOS simulator.
build-watch:
    xcodebuild build \
      -project "{{project}}" \
      -scheme "{{watch_scheme}}" \
      -configuration Debug \
      -destination "generic/platform=watchOS Simulator" \
      -derivedDataPath "{{watch_derived_data}}" \
      -skipMacroValidation \
      -skipPackagePluginValidation \
      | {{beautify}}
