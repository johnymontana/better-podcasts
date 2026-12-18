#!/bin/bash
# Run from the repository root. Only disposable source copies receive the probe.
set -euo pipefail
out=${1:?Provide an empty temporary directory}
out=$(cd "$out" && pwd)
base=6b3248d
candidate=$(git rev-parse HEAD)
echo "Installed upgrade: $base to $candidate"
for scheme in BetterPodcasts RelatedPodcasts; do
  revision=$candidate
  if [[ $scheme == BetterPodcasts ]]; then revision=$base; fi
  mkdir "$out/$scheme"
  git archive "$revision" | tar -xf - -C "$out/$scheme"
  cat scripts/ci/InstalledUpgradeTests.swift >> "$out/$scheme/BetterPodcastsTests/LaunchBaselineTests.swift"
done

device=$(xcrun simctl create "Podcast upgrade $(uuidgen)" com.apple.CoreSimulator.SimDeviceType.iPhone-17 \
  com.apple.CoreSimulator.SimRuntime.iOS-26-5)
trap 'xcrun simctl delete "$device"' EXIT
xcrun simctl bootstatus "$device" -b >/dev/null
destination="platform=iOS Simulator,id=$device"
export TEST_RUNNER_BP_UPGRADE_DEVICE="$device"
TEST_RUNNER_BP_UPGRADE_TRIP=$(uuidgen)
export TEST_RUNNER_BP_UPGRADE_TRIP

probe() {
  local scheme=$1 test=$2 action=$3
  xcodebuild -quiet -project "$out/$scheme/$scheme.xcodeproj" -scheme "$scheme" \
    -destination "$destination" -parallel-testing-enabled NO -onlyUsePackageVersionsFromResolvedFile \
    -clonedSourcePackagesDirPath "$out/SourcePackages" -derivedDataPath "$out/$scheme/DerivedData" \
    -collect-test-diagnostics never -resultBundlePath "$out/$test.xcresult" \
    "-only-testing:${scheme}Tests/InstalledUpgradeTests/$test" "$action"
  xcrun xcresulttool get test-results summary --path "$out/$test.xcresult" |
    jq -e '.passedTests == 1 and .failedTests == 0 and .skippedTests == 0' >/dev/null
  echo "$scheme $test passed"
}

bundle=com.johnymontana.BetterPodcasts
# The installer can move the container. Resolve it again before comparing
# the store path and the original downloads' inodes and sizes.
media_stamp() {
  local support
  support="$(xcrun simctl get_app_container "$device" "$bundle" data)/Library/Application Support"
  test -s "$support/BetterPodcasts.rl" || return 1
  stat -f '%i %z' "$support"/Downloads/*.m4a
}

probe BetterPodcasts testSeed test
stamp=$(media_stamp)
probe RelatedPodcasts testFirstReopen test
test "$(media_stamp)" = "$stamp"
# XCTest may exit before the defaults daemon writes the change. Wait for
# persistence before the next installation moves this container again.
preferences="$(xcrun simctl get_app_container "$device" "$bundle" data)/Library/Preferences/$bundle.plist"
for attempt in {1..30}; do
  if [[ $(plutil -extract appearance raw "$preferences" 2>/dev/null) == dark ]]; then break; fi
  sleep 1
done
test "$(plutil -extract appearance raw "$preferences")" = dark
probe RelatedPodcasts testSecondReopen test-without-building
test "$(media_stamp)" = "$stamp"

study=RelatedPodcastsDesign
xcodebuild -quiet -project "$out/RelatedPodcasts/DesignSpike/$study.xcodeproj" -scheme "$study" \
  -destination "$destination" -derivedDataPath "$out/study" -configuration Debug build
xcrun simctl install "$device" "$out/study/Build/Products/Debug-iphonesimulator/$study.app"
xcrun simctl launch "$device" "$bundle.Design" -preview settings >/dev/null
studyData=$(xcrun simctl get_app_container "$device" "$bundle.Design" data)
if plutil -extract appearance raw "$studyData/Library/Preferences/$bundle.Design.plist" >/dev/null 2>&1; then
  echo "Unexpected appearance preference in the separate Postcard install" >&2
  exit 1
fi
for id in "$bundle" "$bundle.Design"; do
  app=$(xcrun simctl get_app_container "$device" "$id" app)
  plutil -extract CFBundleDisplayName raw "$app/Info.plist"
done
