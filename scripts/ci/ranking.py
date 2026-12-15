"""Compare only the synthetic search attachments from the scheduled simulator suite."""

import json
import math
import subprocess
import tempfile
from pathlib import Path


def attachment(bundle, test, name):
    with tempfile.TemporaryDirectory() as output:
        subprocess.run([
            "xcrun", "xcresulttool", "export", "attachments", "--path", bundle,
            "--test-id", test, "--output-path", output,
        ], check=True, stdout=subprocess.DEVNULL)
        manifest = json.loads(Path(output, "manifest.json").read_text())
        [filename] = [item["exportedFileName"] for run in manifest for item in run["attachments"]
                      if item["suggestedHumanReadableName"].startswith(name + "_")]
        return json.loads(Path(output, filename).read_text())


def regressions(baseline, candidate):
    """Apply the frozen search-v1 rule to unrounded, paired scores."""
    failed = []
    reference, measured = baseline["aggregate"], candidate["aggregate"]
    if measured["violations"]:
        failed.append("violations")
    for key in ("misses", "repeatedShows"):
        if measured[key] > reference[key]:
            failed.append(key)
    for key in ("recall10", "ndcg10"):
        if measured[key] < reference[key]:
            failed.append(key)
        if candidate["slices"]["paraphrase"][key] < baseline["slices"]["paraphrase"][key] + 0.10:
            failed.append("paraphrase." + key)
        for old, new in zip(baseline["results"], candidate["results"]):
            if old["slice"] == "exact" and old[key] is not None and new[key] < old[key]:
                failed.append(old["id"] + "." + key)
    return failed


def p95(values):
    return sorted(values)[math.ceil(len(values) * 0.95) - 1]


def report(bundle):
    baseline = attachment(bundle, "SearchBenchmarkTests/testReproducibleOfflineBaseline()", "search-baseline")
    experiment = attachment(bundle, "HybridSearchTests/testJudgedOfflineSearch()", "search-experiments")
    rows = attachment(bundle, "RankingEvaluationTests/testOfflineRankingAndRebuild()", "ranking-matrix")
    if (baseline["version"] != "search-v1" or baseline["version"] != experiment["version"]
            or baseline["sha256"] != experiment["sha256"] or baseline["heldOut"] != 44):
        raise ValueError("The two reports must use the same frozen judgments")
    modes = {**baseline["modes"], **experiment["modes"]}
    if set(modes) != {"keyword", "graph", "combined", "exactSemantic", "hybrid"}:
        raise ValueError("Missing comparison mode")
    reference = modes["combined"]
    requests = [(r["id"], r["slice"]) for r in reference["results"]]
    for mode in modes.values():
        if len(set(requests)) != 44 or [(r["id"], r["slice"]) for r in mode["results"]] != requests:
            raise ValueError("Different evaluation inputs")
    control = reference["aggregate"]
    if (control["violations"] or control["misses"] != 12 or control["repeatedShows"] != 18
            or not math.isclose(control["recall10"], 0.5943833943833945, rel_tol=1e-14)
            or not math.isclose(control["ndcg10"], 0.6575459426744507, rel_tol=1e-14)
            or any(reference["slices"]["exact"][key] != 1 or reference["slices"]["paraphrase"][key] != 0
                   for key in ("recall10", "ndcg10"))):
        raise ValueError("Combined control changed since search-v1")
    failures = {name: regressions(reference, mode) for name, mode in experiment["modes"].items()}
    if experiment["encoder"] == "baseline fallback":
        for reasons in failures.values():
            reasons.append("no encoder")
    required = {("empty", 0, False)} | {
        (name, count, semantic) for name in ("fresh", "upgrade")
        for count in (1000, 5000, 10000) for semantic in (False, True)
    }
    for row in rows:
        semantic = "encoder" in row
        required.remove((row["library"], row["passages"], semantic))
        values = row["warmMS"]
        if len(values) != 20 or not all(math.isfinite(x) and x >= 0 for x in values):
            raise ValueError("Expected 20 warm measurements per configuration")
        row["p95MS"] = p95(values)
        if semantic and (row["encoder"] == "baseline fallback" or row["encoder"] != experiment["encoder"]):
            row["targetMet"] = None
        else:
            row["targetMet"] = row["p95MS"] <= (500 if semantic else 200)
    if required:
        raise ValueError("Missing scheduled ranking samples")
    return {
        "version": baseline["version"], "sha256": baseline["sha256"], "encoder": experiment["encoder"],
        "modes": {name: {key: mode[key] for key in ("aggregate", "slices")} for name, mode in modes.items()},
        "failedQualityChecks": failures,
        "shows": 324, "starterEpisodes": 972, "measurements": rows,
        "default": "combined", "semanticCap": 0, "hardwareReview": "pending",
    }
