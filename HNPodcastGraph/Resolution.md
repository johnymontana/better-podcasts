# How the resolver checks publisher evidence

[Stage interfaces](STAGES.md) · [Resolver](hn_podcast_graph/resolve.py) · [Publisher client](hn_podcast_graph/_publisher.py) · [Synthetic examples](tests/test_resolve.py)

Under [ADR 0035](../Docs/adr/0035-hn-research-graph.md), a candidate
describes what an HN author might mean. A publisher check
establishes what the publisher lists. The original hypothesis, confidence,
reason, alternatives and stance stay in the extraction.

## Discovery and identity

Use a link on the span, or a hypothesis URL only when that URL appears in
the captured post or an attributed ancestor. An author can link a feed
directly. On a linked page, check one advertised RSS alternate. If the
page names a PodcastSeries, require the normalized RSS title to match
that series. Keep a conflicting feed as inconclusive evidence and use
the series title for directory matching.

Search the US Apple podcast directory by
show title, or look up an explicit Apple podcast ID. Check up to five
results. A title search requires equal normalized titles, ignoring case,
spacing and punctuation. Directory rank alone never selects a show.

An RSS channel must have a title and an audio enclosure. Inspect enclosure
metadata only. A publisher page with explicit PodcastSeries metadata and
a same-site series URL can establish a show without a usable feed. Prefer
an Apple collection ID corroborated by publisher metadata, then an RSS
podcast:guid, then the final feed or canonical publisher page URL. Reconcile
aliases sharing a final feed URL before assigning fallback IDs.

An Apple link on a publisher page is a lookup hint. A page advertising
another show keeps its own series URL as its identity when supported by
same-site PodcastSeries metadata. Keep the conflicting RSS title as
inconclusive evidence. Assign the Apple ID only through a checked directory
feed. For a page lookup, its RSS title must match the advertised feed or
series title after normalization. An explicit Apple link supplied by the
HN author can identify a directory entry directly.

Keep competing shows provisional unless a supplied link identifies one.
A second matching directory entry can indicate ambiguity even if its feed
is missing. Different publisher GUIDs for the same Apple ID disqualify that
ID across mentions. Retain the conflicting checks on the provisional targets.

Prefer an RSS item whose link matches the canonical episode page. Next
consider an explicitly attributed publisher episode page. It needs
PodcastEpisode and matching series metadata, or audio, an Open Graph title,
a matching Apple podcast ID and a site linked by the feed. Fall back to a
normalized RSS title match. Within the strongest available evidence, group
items by show-scoped GUID or canonical URL and keep their supporting checks.
Leave competing identities provisional under the mention ID and hypothesis
index. A short feed cannot establish that a missing episode
never existed. Series mentions stay at show level outside both analyses.

## Which associations count

Both sets require a single publisher-backed identity for the selected
hypothesis. Check each association against its own observed titles, links
and publisher checks before combining evidence for display. A verified
check on another mention cannot qualify this one. When aliases differ,
use the lexicographically first observed name for display and order checks
by URL so input order has no effect. The cutoffs below are analysis choices. Scores have no
probability calibration.

- **Headline** requires a sole hypothesis scoring at least 0.90, plus
  either an identifying link on the span, a whole normalized quote equal
  to the publisher title, or an initialism whose expansion occurs in an
  attributed ancestor. “Example” alone cannot establish a headline match
  for “Example for Gardeners”.
- **Broader** includes those matches and the unique highest-scored
  hypothesis when it scores at least 0.65 and leads any runner-up by
  at least 0.15. It can include an indirect description of a verified
  entity. At most one interpretation per mention counts.
- **Corrections** override association selection. A selected, verified
  hypothesis qualifies for both sets. Other alternatives remain visible
  as rejected. Selecting an unsupported target cannot supply evidence,
  establish episode parentage or promote a series. A null selection
  excludes the mention.

Each hypothesis gets one `CandidateOutcome` before the resolver merges
targets for display. In Python, construct a candidate with
`outcome=CandidateOutcome.HEADLINE` or another decision. Read the derived
`status`, `headline` and `broader` properties on the candidate. Saved JSON
and `CANDIDATE` edges keep these three properties. Decoding rejects
combinations outside this table and requires actual booleans.

| Outcome | `status` | `headline` | `broader` |
|---|---|---|---|
| Headline | resolved | true | true |
| Broader only | ambiguous | false | true |
| Ambiguous outside both sets | ambiguous | false | false |
| Missing publisher support | provisional | false | false |
| Rejected by review | rejected | false | false |

Each optional `Correction` needs a capture-specific `mention_id`, zero-based
`hypothesis_index` or null, and a nonempty `reason`. The optional
`stance` is an override for analysis. The original stance stays intact.
Duplicate or foreign choices and out-of-range indexes fail validation.

## Resolver entry points

Python callers of the removed `resolve` function now choose an operation
from `hn_podcast_graph.resolve` and omit the `replay` flag. All take
`capture, extractions, run_dir` and share the same matching rules.
Only live resolution can make requests or save data.

- `resolve_live(..., corrections=None)` binds choices in
  `resolve/revision.json` to the capture, normalization and ordered
  extraction. Resume restores those choices unless replacements are
  supplied. A top-level `manifest.json` closes this path.
- `resolve_original(...)` requires the saved binding and all requested
  observations. On sealed runs it also checks the manifest's correction
  digest. Missing, invalid or stale bindings fail.
- `resolve_preview(..., corrections=choices)` replaces pre-seal
  `replay=True` calls with a list of corrections. It requires the saved
  extraction binding and tries the replacements without saving them.
- `resolve_reviewed(..., review=revision, baseline=study.resolution)`
  accepts a `Revision` and the original resolution after the pipeline
  verifies the baseline. It checks the original binding, validates
  observations and applies the new review in memory.
- `resolve_frozen(..., corrections=None)` previews original or reviewed
  spans with only the supplied choices. It skips the binding and requires
  all requested observations.

For a sealed run use `resolve_original` to restore the saved choices.
Both `resolve_live` and `resolve_preview` reject sealed runs, even with
`corrections=[]`. To publish a revision, pass it to the pipeline for
baseline verification. The `run`, `resume` and `replay` CLI is unchanged.

## Reviewing omissions

[ADR 0036](../Docs/adr/0036-hn-evidence-revisions.md) keeps the original
study intact. [Reviewed replay](README.md#review-missed-mentions-and-corrections)
requires its verified export, manifest and private inputs. Compare the original
graph reconstructed from the frozen capture, model results, usage and stored
decisions with both the baseline evidence digest and manifest. Check the saved
resolver binding and compare original source URLs, times and response digests
with cached observations, including failed requests. A missing required cache
file or a changed baseline fails review. This permits new matching rules to
produce a different graph without weakening plain replay's manifest check.

A revision can add a show or episode even to a post with zero extracted
mentions. Record the reason and a complete scored mention on that post.
Duplicate spans of the same kind, wrong quotes, unavailable posts, foreign
links, invalid ancestors and stale choices fail validation. Use only URLs
in that post or its attributed context. Review all alternatives on a span
together. Selection, exclusion and stance overrides use the same correction
rules as the original mentions.

Match original and added hypotheses in one pass against observations from
the baseline. A new directory query or publisher link absent from the frozen
study provides no evidence. No requests are sent. Unverified additions
remain provisional or ambiguous and expose a `CANDIDATE.support_note`.
Neither a reviewer score nor a selection can supply a missing publisher check.

## Frozen observations

Requests run serially over public HTTPS. Directory requests are spaced
at least 3.2 seconds apart. Each URL allows one retry for transient
failures. A Retry-After beyond 30 seconds defers further checks on that
host and records a failure. Limit each lookup to three redirects, an
8-second socket timeout, a 25-second body deadline and 8 MiB of metadata.
Ignore audio destinations and never follow enclosure URLs.

Each observed URL has one private `resolve/<SHA-256 of URL>.json.gz`
record. It contains the URL, retrieval time, HTTP status when available,
redirect destination or error, and the base64-encoded metadata and
SHA-256 digest when read. Feed snapshots can contain other items. Only
matching evidence enters the graph. Missing, inconclusive and failed
observations survive resume. The publisher client checks frozen URLs
and digests without DNS or network requests. Reviewed replay requires
every observation attested by the original graph, even if a new rule
no longer uses it. When several targets cite the same URL, replay compares
each check to the same saved observation. A successful response may support
different conclusions for different targets. Other URLs cannot supply new
evidence, even if a file for the URL happens to exist in the cache.
