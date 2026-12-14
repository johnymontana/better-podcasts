# Pull request checks

[CI](../.github/workflows/ci.yml) runs on every pull request and push to `main`.
Require all three check names on `main` for [issue #1](https://github.com/johnymontana/better-podcasts/issues/1).

| Check | What it covers |
| --- | --- |
| BetterPodcasts (network-dependent UI) | The iOS 17+ Swift 6 player, parser, persistence and navigation tests. Artwork and show feeds can still contact publishers until [#2](https://github.com/johnymontana/better-podcasts/issues/2). |
| BetterPodcastsDesign walkthroughs | The separate [Postcard walkthroughs](../DesignSpike/Walkthrough/Walkthrough.swift) for Discover → Acquired → mini player, Library → Build a mix, Offline and transcript search. |
| Projects and ADRs | XcodeGen regeneration of both projects and validation of the [decision graph](adr-vault.md). |

The two schemes run independently, including on changes to the mock. The mock uses fixtures
for [D1, L1 and L2](../DesignSpike/UserStories.md). Verify real playback, downloads and
disconnected operation through the [production release checks](Delivery.md#phase-3).

## Run locally

Use a clean checkout on Apple silicon. The [macOS 26 runner](https://github.com/actions/runner-images/blob/main/images/macos/macos-26-arm64-Readme.md)
uses Xcode 26.6 and an installed iPhone 17 simulator with iOS 26.5. Select that Xcode
with `DEVELOPER_DIR` if necessary. Have Python 3 and `jq` on your path.
No signing account, development team or provisioning profile is needed.

Run these commands from the repository root. The [installer](../scripts/ci/install-tools.sh)
downloads [XcodeGen 2.46.0](https://github.com/yonaskolb/XcodeGen/releases/tag/2.46.0)
and the [Relate 1.6.0 CLI](https://github.com/relatedb/relate/releases/tag/v1.6.0)
(`relate-darwin-arm64`), verifies their SHA-256 digests and installs them in a temporary directory.

```sh
tools=$(mktemp -d)
bash scripts/ci/install-tools.sh "$tools"
export PATH="$tools/xcodegen/bin:$tools:$PATH"
bash scripts/ci/check-projects.sh
python3 scripts/check_adrs.py

results=$(mktemp -d)
bash scripts/ci/test.sh BetterPodcasts "$results/player"
bash scripts/ci/test.sh BetterPodcastsDesign "$results/design"
```

The generation check uses **committed HEAD** in a temporary directory. Commit any changes
to the manifests, generated projects, shared schemes and plist before comparing.
The production test command verifies Relate 1.6.0 in `Package.resolved`, restricts SwiftPM
to the lockfile and fails on a rewrite. CI caches only `SourcePackages` by architecture,
Xcode build and lockfile hash.

Both commands unset `TEST_RUNNER_BP_LIVE_TESTS`. The summary lists the skipped
`LiveMediaTests/testDownloadAndPlayLocalEpisode` and `NavigationTests/testAddLiveEpisodeToPlaylist`
separately. A successful run gives no guarantee of network isolation. On failure, CI
keeps only the scheme’s summary log and `.xcresult` for three days. The log contains
counts, timing, exit status and test identifiers. Verbose diagnostics are disabled.
Result bundles may include test screenshots, so use isolated test data.

## Hosted rehearsal

Use a disposable pull request and record its SHA, runner image, Xcode build, simulator,
cache result, counts, skips and elapsed time for each run.

1. Start with a cache miss. If a cache already exists, temporarily add a unique suffix
   to the cache key on the rehearsal branch. Check all three results and the two live skips.
2. Re-run the same commit. Confirm a cache hit and compare counts and timings.
3. Add `XCTFail("CI rehearsal")` to `FeedClientTests.testRSS()`. Confirm only the
   production check fails. Inspect the failure log and result bundle, then revert the change.
4. Change the `REFERENCES` target in [ADR-0003](adr/0003-on-device-library.md)
   to `[[adr/9999-missing]]`. Confirm **Check ADR vault** fails in **Projects and ADRs**.
   Restore the reference.
5. Restore the cache key if changed and confirm all checks pass before merge.
