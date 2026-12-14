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
