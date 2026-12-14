#!/bin/bash
set -euo pipefail
scheme=${1:?Provide the scheme}
out=${2:?Provide a result directory}
unset TEST_RUNNER_BP_LIVE_TESTS BP_LIVE_TESTS
mkdir -p "$out"
case "$scheme" in
  BetterPodcasts)
    project=BetterPodcasts.xcodeproj
    lock="$project/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
    jq -e '.pins[] | select(.identity == "relate" and .state.version == "1.6.0" and
      .state.revision == "2b535825d8217c709bbf6ce0a199e62317afa9b7") | .state' "$lock" ||
      { echo "Missing or changed Relate 1.6.0 pin in $lock" >&2; exit 1; }
    ;;
  BetterPodcastsDesign) project=DesignSpike/BetterPodcastsDesign.xcodeproj ;;
  *) echo "Unknown scheme $scheme" >&2; exit 1 ;;
esac

device=$(xcrun simctl list devices available --json | jq -er '
  .devices["com.apple.CoreSimulator.SimRuntime.iOS-26-5"][] | select(.name == "iPhone 17") | .udid') ||
  { echo "Install an iPhone 17 simulator with iOS 26.5." >&2; exit 1; }
echo "Testing $scheme on iPhone 17, iOS 26.5"
xcrun simctl bootstatus "$device" -b
bundle="$out/$scheme.xcresult"
status=0
xcodebuild -project "$project" -scheme "$scheme" \
  -destination 'platform=iOS Simulator,name=iPhone 17,OS=26.5' \
  -parallel-testing-enabled NO -onlyUsePackageVersionsFromResolvedFile \
  -clonedSourcePackagesDirPath "$out/SourcePackages" -derivedDataPath "$out/DerivedData" \
  -collect-test-diagnostics never -resultBundlePath "$bundle" -quiet test || status=$?

# Keep counts and test identifiers. Leave assertion contents and app output out of the log.
{
  echo "$scheme xcodebuild exit $status"
  if [[ -d $bundle ]]; then
    xcrun xcresulttool get test-results summary --path "$bundle" |
      jq -r '"Passed \(.passedTests), failed \(.failedTests), skipped \(.skippedTests), \((.finishTime - .startTime) | round)s"'
    xcrun xcresulttool get test-results tests --path "$bundle" |
      jq -r '.. | objects | select(.nodeType == "Test Case" and .result != "Passed") |
        "\(.result) \(.nodeIdentifier)"'
  fi
} | tee "$out/$scheme.log"
if [[ $scheme == BetterPodcasts ]]; then
  git diff --exit-code HEAD -- "$lock"
fi
exit "$status"
