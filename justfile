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

# The only iPhone simulator this project uses.
ios_simulator := "iPhone 13 mini"
watch_simulator := "Apple Watch Series 11 (46mm)"

# List the available recipes.
default:
    @just --list

# Fail early when a required simulator is not installed.
[private]
require-simulator name:
    #!/usr/bin/env bash
    if ! xcrun simctl list devices available | grep -q "{{name}}"; then
        echo "No available simulator named {{name}}" >&2
        exit 1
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
      -destination "platform=iOS Simulator,name={{ios_simulator}}" \
      -derivedDataPath "{{ios_derived_data}}" \
      -skipMacroValidation \
      -skipPackagePluginValidation

# Build the watch app for the watchOS simulator.
build-watch:
    xcodebuild build \
      -project "{{project}}" \
      -scheme "{{watch_scheme}}" \
      -configuration Debug \
      -destination "generic/platform=watchOS Simulator" \
      -derivedDataPath "{{watch_derived_data}}" \
      -skipMacroValidation \
      -skipPackagePluginValidation

# Run the unit tests on the iPhone mini, then build all targets.
test: test-ios-unit build

# Run StepCoTests on the iPhone mini. Extra xcodebuild flags pass through.
test-ios-unit *ARGS:
    xcodebuild test \
      -project "{{project}}" \
      -scheme "{{ios_scheme}}" \
      -configuration Debug \
      -destination "platform=iOS Simulator,name={{ios_simulator}}" \
      -derivedDataPath "{{ios_derived_data}}" \
      -skipMacroValidation \
      -skipPackagePluginValidation \
      {{ARGS}}

# Build, install, and launch the iOS app on the iPhone mini.
dev-ios: (require-simulator ios_simulator) build-ios
    xcrun simctl boot "{{ios_simulator}}" || true
    open -a Simulator
    xcrun simctl install "{{ios_simulator}}" "{{ios_derived_data}}/Build/Products/Debug-iphonesimulator/StepCo.app"
    xcrun simctl launch "{{ios_simulator}}" com.nixypanda.StepCo

# Build, install, and launch the watch app.
dev-watch: (require-simulator watch_simulator) build-watch
    xcrun simctl boot "{{watch_simulator}}" || true
    open -a Simulator
    xcrun simctl install "{{watch_simulator}}" "{{watch_derived_data}}/Build/Products/Debug-watchsimulator/StepCoWatch.app"
    xcrun simctl launch "{{watch_simulator}}" com.nixypanda.StepCo.watchkitapp

# Pair, boot, install, and launch the iPhone mini and watch.
dev-paired: (require-simulator ios_simulator) (require-simulator watch_simulator) build-ios
    xcrun simctl pair "{{watch_simulator}}" "{{ios_simulator}}" > /dev/null || true
    xcrun simctl boot "{{ios_simulator}}" || true
    xcrun simctl boot "{{watch_simulator}}" || true
    xcrun simctl bootstatus "{{ios_simulator}}" -b
    xcrun simctl bootstatus "{{watch_simulator}}" -b
    open -a Simulator
    xcrun simctl install "{{ios_simulator}}" "{{ios_derived_data}}/Build/Products/Debug-iphonesimulator/StepCo.app"
    xcrun simctl install "{{watch_simulator}}" "{{ios_derived_data}}/Build/Products/Debug-watchsimulator/StepCoWatch.app"
    xcrun simctl launch "{{ios_simulator}}" com.nixypanda.StepCo
    xcrun simctl launch "{{watch_simulator}}" com.nixypanda.StepCo.watchkitapp

# Format all Swift sources in place.
format: format-swift

# Format all Swift sources in place.
format-swift:
    nix run nixpkgs#swift-format -- \
      --configuration .swift-format.json \
      --in-place \
      --recursive \
      .

# Check Swift formatting without changing files.
check-swift-format:
    nix run nixpkgs#swift-format -- \
      --configuration .swift-format.json \
      --recursive \
      --strict \
      .

# Check formatting and run the full test suite.
check: check-swift-format test
