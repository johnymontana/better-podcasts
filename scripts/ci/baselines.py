"""Export only known numeric XCTest activities from the isolated baseline lane."""

import json
import re
import statistics
import subprocess
import sys


def results(kind, *args):
    return json.loads(subprocess.check_output([
        "xcrun", "xcresulttool", "get", "test-results", kind, "--path", sys.argv[1], *args
    ]))


summary = results("summary")
if summary["failedTests"] or summary["skippedTests"] or summary["passedTests"] != 4:
    sys.exit("Expected three hosted baseline tests and one UI test to pass.")

metrics = {}
for test, names in {
    "LaunchBaselineTests/testEmptyOffline()": "empty_open empty_reopen",
    "LaunchBaselineTests/testUpgradeOffline()": "upgrade_open upgrade_reopen",
    "LaunchBaselineTests/testFullImportAndRefreshDuringPlayback()":
        "full_import full_refresh full_checkpoint full_reopen playback_window playback_lag stall_count",
    "LaunchBaselineUITests/testOfflineDiscoverAndPlayer()": "fresh_discover cold_discover warm_discover",
}.items():
    runs = results("activities", "--test-id", test)["testRuns"]
    for name in names.split():
        values = [int(match[1]) for run in runs for activity in run["activities"]
                  if (match := re.fullmatch(rf"BP_METRIC {name} ([0-9]+)", activity["title"]))]
        if len(values) != (3 if name in ("cold_discover", "warm_discover") else 1):
            sys.exit(f"Missing or duplicate samples for {name}")
        metrics[name] = values

device = summary["devicesAndConfigurations"][0]["device"]
cold = metrics["cold_discover"]
print(json.dumps({
    "revision": subprocess.check_output(["git", "rev-parse", "HEAD"], text=True).strip(),
    "build": "BetterPodcasts Debug",
    "xcode": subprocess.check_output(["xcodebuild", "-version"], text=True).splitlines(),
    "device": {k: device[k] for k in ("platform", "modelName", "osVersion", "osBuildNumber")},
    "corpora": ["empty-v1", "legacy-v0", "full-v1-324x3"],
    "stalls": metrics.pop("stall_count")[0],
    "samples_ms": metrics,
    "cold_discover": {
        "n": len(cold), "mean_ms": round(statistics.mean(cold), 2),
        "sample_variance_ms2": round(statistics.variance(cold), 2),
        "over_2000_ms": sum(value > 2000 for value in cold),
    },
}, indent=2))
