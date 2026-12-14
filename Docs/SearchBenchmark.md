# Judged offline search

[4A · #19](https://github.com/johnymontana/better-podcasts/issues/19) protects
[D3](../DesignSpike/UserStories.md#d3-search-by-phrase-or-idea).
The [Postcard Search screen](../DesignSpike/Previews/search.png) puts **On this device**
below the field. In production it narrows the episode list to verified files.
For this benchmark, use the production search repository on a temporary library.
The design study's suggested prompts and guest cards supply no judgments.

## Frozen inputs

[SearchCorpusV1.json](../BetterPodcastsTests/SearchCorpusV1.json) is `search-v1`,
SHA-256 `72384e1c4c350e970aa5465b59bcb110e5bff5b0740294c474e7752afb25cf74`.
It contains 22 synthetic episodes on four catalog shows. All notes, timings,
listener state and votes are invented for testing. No claim is made about an
actual publisher, HN author or recommendation. For the synthetic stance review,
contributor 2 explicitly endorses Acquired, Hardcore History and Cheeky Pint
together. Contributor 3 endorses Acquired and Cheeky Pint but criticizes
99% Invisible. That gives the three other shows one, two and zero supporters
respectively when Acquired is the seed.

The first seven episodes preserve the [eligibility cases](CI.md#eligibility-corpus-v1).
`downloaded` gets the local silent clip. Remove `deleted` files before any
lookup. Remaining IDs are listings. Only the listed progress and completion
overrides apply. Times are seconds. Each request's `scope` points into
`filters`. Its `eligible` array is the complete independently specified set
before text retrieval, including irrelevant episodes. The term is retrieval
input so a semantic match need not contain the literal words. For every
scope, clear the term and compare **all** eligible IDs with
[ADR-0015](adr/0015-episode-eligibility.md) before scoring.

Only T01–T03 in `tuning` may be used to choose weights or prompts.
Keep the 44 requests in `evaluation` held out. E01–E14 ask for specific
episode titles, P01–P12 express ideas in other words, F01–F18 test topics
and filters including deliberately impossible combinations. The intent
determines the slice. For example E01 seeks the named episode while F01
asks for any playable explanation of payment networks.

The manual grade is **2** for a direct answer or requested title, **1** for
useful related context and **0** for all other IDs. Grade content before
applying constraints. Preserve positive grades on unavailable, criticized,
finished and over-budget examples. Changing the corpus, rubric, split or
comparison rule requires a new version and new baseline before testing
another candidate. Never relabel from returned IDs.

## Metrics

- Keep the ranker's order. Tied scores use ascending stable episode ID.
  Reject duplicate episodes. Score the first ten. Check every returned ID
  against the scope even when its grade is zero or it falls below tenth.
- Recall@10 is the number of retrieved eligible positive IDs divided by the
  full count of eligible positives, including those beyond the first ten.
  For nDCG@10 sum `(2^grade - 1) / log2(rank + 1)` from rank one and divide
  by the same sum for the ten largest eligible grades in descending order.
- Average both ratios over answerable requests with equal weight, overall
  and separately for each slice. A miss means no eligible positive in ten
  despite at least one possible answer. Both ratios are zero on a miss.
  Count zero-answer requests separately and omit them from both means and
  misses. Still check every hard constraint. Count repeated shows as total
  slots beyond the first per show within each top ten, across all requests.
- Preserve fixture and offending IDs. Any forbidden result fails the run
  regardless of the other metrics. Inspect the keyword, graph and combined
  rankings from the same production path. All three use the literal phrase
  as a candidate condition. Graph sorts by shared supporter count, keyword
  by text score and combined by supporter count then text score.

## Decision for #24

Freeze this rule before inspecting any semantic scores. Compare exact semantic
retrieval and hybrid separately with **combined** on the identical held-out
requests. Require zero violations, no reduction in either aggregate mean
or in either score on any answerable exact-title request, and **at least
+0.10 absolute** in both paraphrase means. This requires more than one
new perfect answer out of twelve if starting from zero. Require no more
misses or repeated shows overall. Compare unrounded scores.

These are proposed quality thresholds for
[#24](https://github.com/johnymontana/better-podcasts/issues/24). Keep the
deterministic path if the candidate fails, hardware evidence is missing
or indexing compromises playback, memory or latency. Report even a no-go.
This small synthetic corpus cannot establish field quality or device cost.

## Reproduce the benchmark

Use Xcode 26+ with the pinned Relate package resolved and an installed
simulator. The [test host](CI.md#isolated-player-tests) uses fixture services
and a new UUID for each temporary library. It imports the reviewed synthetic
edges, installs local clips with the real download verifier and switches to
Offline mode before searching. No remote feeds, system models or prototype
services participate.

```sh
out=$(mktemp -d)
xcodebuild -project BetterPodcasts.xcodeproj -scheme BetterPodcasts \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
  -parallel-testing-enabled NO -only-testing:BetterPodcastsTests/SearchBenchmarkTests \
  -resultBundlePath "$out/search.xcresult" test
bash scripts/ci/export-search.sh "$out/search.xcresult" "$out/search-baseline.json"
jq '.modes | map_values(del(.results))' "$out/search-baseline.json"
```

Require four passes and zero failures or skips. The hosted test builds two
independent stores and compares the entire encoded report byte for byte.
The [CI job](../.github/workflows/ci.yml) also runs this suite with every
isolated production run and exports the `search-baseline` JSON artifact for
14 days. Inspect `modes.<mode>.results` for each request's ordered IDs,
forbidden IDs and individual scores. Missing scores mark no eligible answer.
The report contains synthetic IDs and metrics only.

Follow the production **Search → payment networks → On this device** path
through `testPaymentNetworksAndNegativeSupport`. Check that Acquired resolves
as a show. **All results** includes Payment Networks (`wires`). The device scope
keeps only `chip` and `gate`. Requiring a shared recommendation with Acquired
admits only `chip` for that phrase. With the device filter, Mint must be empty.
The paraphrase in P01 can earn credit for `settle` and `chip` without the
literal phrase. F04–F08 have no eligible positive. F09 checks ascending IDs
on tied partial episodes.

For [#24](https://github.com/johnymontana/better-podcasts/issues/24), use
the same [runner](../BetterPodcastsTests/SearchBenchmarkTests.swift) in a
hosted test. Call `searchBenchmark()` for the corpus, repository, library and
downloads. Prepare the candidate on that repository's store. Call
`corpus.evaluate(corpus.evaluation, mode: name, library: library)` with a
trailing closure that takes the typed query and speed-adjusted library and
returns the candidate's ordered episode IDs using those downloads. Run once
for exact semantic and once for hybrid. Use `corpus.tuning` separately when
choosing weights. Do not pass the expected sets into retrieval.

## Measured baseline

Xcode 27.2 (27B52), iPhone 17 Pro simulator, iOS 26.5, Relate 1.6.0.
The three modes found a relevant episode on 27 of 39 answerable requests.
All twelve misses were paraphrases. All five impossible requests were empty.
Each mode had 18 repeated show slots and zero violations.

| Mode | Slice | Recall@10 | nDCG@10 |
| --- | --- | ---: | ---: |
| Keyword | Overall | 0.594383 | 0.657711 |
| Graph | Overall | 0.594383 | 0.648530 |
| Combined | Overall | 0.594383 | 0.657546 |
| Keyword | Exact | 1 | 1 |
| Graph | Exact | 1 | 0.982709 |
| Combined | Exact | 1 | 1 |
| All three | Paraphrase | 0 | 0 |

For this version the minimum aggregate scores are **0.5943833943833945**
recall and **0.6575459426744507** nDCG. Each exact-title score must remain
1. Both paraphrase scores must reach 0.10. Allow at most 12 misses, 18
repeated slots and zero violations. The lexical candidate condition explains
why switching to graph order alone recovers none of the paraphrases.
No semantic ranking, playback or hardware performance is qualified here.
