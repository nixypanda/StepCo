# StepCo — command runner
#
# Run `just <command>` from the repository root. If `just` is not installed,
# use `nix run nixpkgs#just -- <command>`.

set shell := ["bash", "-euo", "pipefail", "-c"]

project := "StepCo.xcodeproj"
ios_scheme := "StepCo"
watch_scheme := "StepCoWatch"
ios_derived_data := ".build/DerivedData"
watch_derived_data := ".build/DerivedDataWatch"
watch_device_derived_data := ".build/DerivedDataWatchDevice"
developer_dir := `xcode-select -p`
# Trim xcodebuild's log spam down to warnings, errors, tests, and a summary.
beautify := "nix run nixpkgs#xcbeautify -- --quiet --is-ci --disable-logging"

# Resolve simulators to UDIDs: xcodebuild resolves name=... against the latest
# runtime, and the iPhone 13 mini only exists on an older runtime.
# iPhone 13 mini is the only iPhone simulator this project uses.
ios_simulator_id := `python3 scripts/simulator_udid.py "iPhone 13 mini"`
watch_simulator_id := `python3 scripts/simulator_udid.py "Apple Watch Series 11 (46mm)"`

# List the available recipes.
default:
    @just --list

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

# Regenerate StepCo.xcodeproj from project.yml.
generate:
    nix run nixpkgs#xcodegen -- generate

# Build the iOS app and the watch app.
build: build-ios build-watch

# Build the iOS app for the iPhone mini simulator.
build-ios:
    xcodebuild build \
      -project "{{project}}" \
      -scheme "{{ios_scheme}}" \
      -configuration Debug \
      -destination "platform=iOS Simulator,id={{ios_simulator_id}}" \
      -derivedDataPath "{{ios_derived_data}}" \
      -skipMacroValidation \
      -skipPackagePluginValidation \
      | {{beautify}}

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

# Build the signed Release .ipa for real devices (team CR2269QVDK).
[positional-arguments]
build-ios-ipa *ARGS:
    python3 scripts/build_ipa.py "$@"

# Run the unit tests on the iPhone mini, then build all targets.
test: test-ios-unit build

# Run StepCoTests on the iPhone mini. Extra xcodebuild flags pass through.
test-ios-unit *ARGS:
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

# Build, install, and launch the iOS app on the iPhone mini.
dev-ios: build-ios
    xcrun simctl bootstatus "{{ios_simulator_id}}" -b
    just open-simulator
    xcrun simctl install "{{ios_simulator_id}}" "{{ios_derived_data}}/Build/Products/Debug-iphonesimulator/StepCo.app"
    xcrun simctl launch "{{ios_simulator_id}}" com.nixypanda.StepCo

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
dev-paired: build-ios
    xcrun simctl pair "{{watch_simulator_id}}" "{{ios_simulator_id}}" > /dev/null || true
    xcrun simctl bootstatus "{{ios_simulator_id}}" -b
    xcrun simctl bootstatus "{{watch_simulator_id}}" -b
    just open-simulator
    xcrun simctl install "{{ios_simulator_id}}" "{{ios_derived_data}}/Build/Products/Debug-iphonesimulator/StepCo.app"
    xcrun simctl install "{{watch_simulator_id}}" "{{ios_derived_data}}/Build/Products/Debug-watchsimulator/StepCoWatch.app"
    xcrun simctl launch "{{ios_simulator_id}}" com.nixypanda.StepCo
    xcrun simctl launch "{{watch_simulator_id}}" com.nixypanda.StepCo.watchkitapp

# Format all Swift sources in place.
format: format-swift

# Format all Swift sources in place.
format-swift:
    nix run nixpkgs#swift-format -- format \
      --configuration .swift-format.json \
      --in-place \
      --recursive \
      .

# Check Swift formatting without changing files.
check-swift-format:
    nix run nixpkgs#swift-format -- lint \
      --configuration .swift-format.json \
      --recursive \
      --strict \
      .

# Check formatting and run the full test suite.
check: check-swift-format test
