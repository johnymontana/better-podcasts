"""Export fixture measurements and build metadata from isolated test runs."""

import json
import math
import re
import statistics
import subprocess
import sys


def results(kind, *args):
    return json.loads(subprocess.check_output([
        "xcrun", "xcresulttool", "get", "test-results", kind, "--path", sys.argv[1], *args
    ]))


def samples(runs, name, count):
    values = [int(match[1]) for run in runs for activity in run["activities"]
              if (match := re.fullmatch(rf"BP_METRIC {name} ([0-9]+)", activity["title"]))]
    if len(values) != count:
        sys.exit(f"Missing or duplicate samples for {name}")
    return values


summary = results("summary")
device = summary["devicesAndConfigurations"][0]["device"]
metadata = {
    "revision": subprocess.check_output(["git", "rev-parse", "HEAD"], text=True).strip(),
    "build": "RelatedPodcasts Debug",
    "xcode": subprocess.check_output(["xcodebuild", "-version"], text=True).splitlines(),
    "device": {k: device[k] for k in ("platform", "modelName", "osVersion", "osBuildNumber")},
}

if sys.argv[2:] == ["--discovery"]:
    # The PR bundle also contains unrelated suites and skipped live tests.
    timed = "DiscoveryRegressionTests/testKeywordTimings()"
    for test in (timed, "DiscoveryRegressionTests/testReviewedGraphAndWithdrawalAcrossReopen()",
                 "DiscoveryJourneyTests/testOfflineEndorsementAndReplyAfterRelaunch()"):
        if results("test-details", "--test-id", test)["testResult"] != "Passed":
            sys.exit(f"Expected a pass for {test}")
    runs = results("activities", "--test-id", timed)["testRuns"]
    report = {**metadata, "corpora": ["starter-2026-12-15-977", "discussion-2026-12-15-518-551-101-v4"]}
    for phase in ("cold", "warm"):
        values = [v / 1000 for v in samples(runs, f"keyword_{phase}_us", 20)]
        report[phase] = {
            "samples_ms": values, "n": len(values),
            "p95_ms": sorted(values)[math.ceil(len(values) * 0.95) - 1],
            "sample_variance_ms2": round(statistics.variance(values), 3),
        }
    print(json.dumps(report, indent=2))
    sys.exit(0)

ranking = sys.argv[2:] == ["--ranking"]
expected = 15 if ranking else 4
if summary["failedTests"] or summary["skippedTests"] or summary["passedTests"] != expected:
    sys.exit(f"Expected {expected} baseline tests to pass without skips.")

if ranking:
    from ranking import p95, report

    metadata["ranking"] = report(sys.argv[1])
    runs = results("activities", "--test-id", "RankingEvaluationTests/testOverlappingVectorRevisions()")["testRuns"]
    metadata["ranking"]["overlap"] = {
        "vectors": samples(runs, "overlap_vectors", 1)[0],
        "peakRSSBytes": samples(runs, "overlap_peak_rss_bytes", 1)[0],
    }

    recovery = "TranscriptRecoveryTests/testPlaybackPreemptsSpeechAndRecoversOnceOffline()"
    runs = results("activities", "--test-id", recovery)["testRuns"]
    metadata["fixtureSpeech"] = {
        key: samples(runs, f"speech_{key}", 1)[0]
        for key in ("draft_bytes", "final_bytes", "stalls", "lag_ms")
    }
    search = "RankingEvaluationTests/testTranscriptPassagesAtCapacity()"
    runs = results("activities", "--test-id", search)["testRuns"]
    metadata["transcripts"] = []
    for count in (1000, 5000, 10000):
        prefix = f"vtt_{count}_"
        row = {"passages": count, "provider": "fixture-512",
               "sourceBytes": samples(runs, prefix + "bytes", 1)[0],
               "peakRSSBytes": samples(runs, prefix + "peak_rss_bytes", 1)[0]}
        for mode, target in (("keyword", 200), ("hybrid", 500)):
            elapsed = p95(samples(runs, prefix + mode + "_us", 20)) / 1000
            row[mode] = {"warmP95MS": elapsed, "targetMS": target, "targetMet": elapsed <= target}
        metadata["transcripts"].append(row)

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
        metrics[name] = samples(runs, name, 3 if name in ("cold_discover", "warm_discover") else 1)

cold = metrics["cold_discover"]
print(json.dumps({
    **metadata,
    "corpora": ["empty-v2", "legacy-v0", "full-v2-324x3"],
    "stalls": metrics.pop("stall_count")[0],
    "samples_ms": metrics,
    "cold_discover": {
        "n": len(cold), "mean_ms": round(statistics.mean(cold), 2),
        "sample_variance_ms2": round(statistics.variance(cold), 2),
        "over_2000_ms": sum(value > 2000 for value in cold),
    },
}, indent=2))
