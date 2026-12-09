set shell := ["zsh", "-cu"]

project := "StepCo.xcodeproj"
iphone_scheme := "StepCo"
watch_scheme := "StepCoWatch"
derived_data := ".build/DerivedData"
watch_derived_data := ".build/DerivedDataWatch"
iphone_device := "iPhone 16"
watch_device := "Apple Watch Series 10 (46mm)"

default:
    @nix run nixpkgs#just -- --list

generate:
    nix run nixpkgs#xcodegen -- generate

build: build-iphone build-watch

build-iphone:
    xcodebuild build \
      -project "{{project}}" \
      -scheme "{{iphone_scheme}}" \
      -configuration Debug \
      -destination "platform=iOS Simulator,name={{iphone_device}}" \
      -derivedDataPath "{{derived_data}}" \
      -skipMacroValidation \
      -skipPackagePluginValidation

build-watch:
    xcodebuild build \
      -project "{{project}}" \
      -scheme "{{watch_scheme}}" \
      -configuration Debug \
      -destination "generic/platform=watchOS Simulator" \
      -derivedDataPath "{{watch_derived_data}}" \
      -skipMacroValidation \
      -skipPackagePluginValidation

test: test-unit build

test-unit:
    xcodebuild test \
      -project "{{project}}" \
      -scheme "{{iphone_scheme}}" \
      -destination "platform=iOS Simulator,name={{iphone_device}}" \
      -derivedDataPath "{{derived_data}}" \
      -skipMacroValidation \
      -skipPackagePluginValidation

run-sim: run-sim-iphone

run-sim-iphone: build-iphone
    xcrun simctl boot "{{iphone_device}}" || true
    open -a Simulator
    xcrun simctl install "{{iphone_device}}" "{{derived_data}}/Build/Products/Debug-iphonesimulator/StepCo.app"
    xcrun simctl launch "{{iphone_device}}" com.nixypanda.StepCo

run-sim-watch: build-watch
    if ! xcrun simctl list devices available | grep -q "{{watch_device}}"; then echo "No available watchOS simulator named {{watch_device}}"; exit 1; fi
    xcrun simctl boot "{{watch_device}}" || true
    open -a Simulator
    xcrun simctl install "{{watch_device}}" "{{watch_derived_data}}/Build/Products/Debug-watchsimulator/StepCoWatch.app"
    xcrun simctl launch "{{watch_device}}" com.nixypanda.StepCo.watchkitapp

format:
    nix run nixpkgs#swift-format -- \
      --configuration .swift-format.json \
      --in-place \
      --recursive \
      .

lint:
    nix run nixpkgs#swift-format -- \
      --configuration .swift-format.json \
      --recursive \
      --strict \
      .

run-sim-paired: build-iphone
    xcrun simctl pair "{{iphone_device}}" "{{watch_device}}" > /dev/null || true
    xcrun simctl boot "{{iphone_device}}" || true
    xcrun simctl boot "{{watch_device}}" || true
    xcrun simctl bootstatus "{{iphone_device}}" -b
    xcrun simctl bootstatus "{{watch_device}}" -b
    open -a Simulator
    xcrun simctl install "{{iphone_device}}" "{{derived_data}}/Build/Products/Debug-iphonesimulator/StepCo.app"
    xcrun simctl install "{{watch_device}}" "{{derived_data}}/Build/Products/Debug-watchsimulator/StepCoWatch.app"
    xcrun simctl launch "{{iphone_device}}" com.nixypanda.StepCo
    xcrun simctl launch "{{watch_device}}" com.nixypanda.StepCo.watchkitapp
