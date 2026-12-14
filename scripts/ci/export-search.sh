#!/bin/bash
set -euo pipefail
bundle=${1:?Provide the production xcresult bundle}
report=${2:?Provide a JSON output path}
attachments=$(mktemp -d)
trap 'rm -rf "$attachments"' EXIT
test_id='SearchBenchmarkTests/testReproducibleOfflineBaseline()'
xcrun xcresulttool export attachments --path "$bundle" --test-id "$test_id" --output-path "$attachments"
file=$(jq -er '[.[].attachments[] | select(.suggestedHumanReadableName | startswith("search-baseline")) |
  .exportedFileName] | select(length == 1) | first' "$attachments/manifest.json")
# Preserve the offending IDs on failure. Keep the attachment manifest and device IDs out of the artifact.
cp "$attachments/$file" "$report"
jq -e '.heldOut >= 40 and (.modes | keys == ["combined","graph","keyword"])
  and (.heldOut as $count | all(.modes[]; (.results | length) == $count and .aggregate.violations == 0))' "$report"
xcrun xcresulttool get test-results test-details --path "$bundle" --test-id "$test_id" |
  jq -e '.testResult == "Passed"'
