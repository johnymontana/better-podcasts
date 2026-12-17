#!/bin/bash
set -euo pipefail
copy=$(mktemp -d)
trap 'rm -rf "$copy"' EXIT
# Use the committed tree so xcuserdata and other local files cannot affect generation.
git archive HEAD | tar -x -C "$copy"
(cd "$copy" && xcodegen generate)
(cd "$copy/DesignSpike" && xcodegen generate)

outputs=(RelatedPodcasts.xcodeproj BetterPodcasts/Info.plist DesignSpike/RelatedPodcastsDesign.xcodeproj DesignSpike/Info.plist)
git --work-tree="$copy" diff --exit-code HEAD -- "${outputs[@]}"
extra=$(git --work-tree="$copy" ls-files --others --exclude-standard -- "${outputs[@]}")
if [[ -n $extra ]]; then
  echo "Missing generated files in the checkout:"
  echo "$extra"
  exit 1
fi
