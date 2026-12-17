---
type: adr
area: catalog
date: 2026-12-15
name: 0032-mentioned-episode-listings
status: accepted
tags:
  - hacker-news
  - offline
  - rss
title: Add eligible reviewed episodes to the ordinary starter selection
REFERENCES:
  - "[[adr/0005-starter-catalog]]"
  - "[[adr/0031-reviewed-episode-evidence]]"
SUPERSEDES:
  - "[[adr/0005-starter-catalog]]"
---

# 0032: Add eligible reviewed episodes to the ordinary starter selection

## Context

The [approved D1 and L1 design](../../docs/design/hn-episode-mentions/design.md)
lets a listener save and queue an older mention before the first feed check.
A short archive may omit it permanently.

## Decision

Keep the ordinary selection of up to three per show in parser order and all
safety and editorial exclusions of [ADR-0005](./0005-starter-catalog.md).
For either certainty in [ADR-0031](./0031-reviewed-episode-evidence.md),
include every approved listed target once. Reuse an ordinary entry by ID,
then append missing targets in ID order. Require the exact catalog show and
feed. Use FeedClient's lowercase SHA-256 of UTF-8 show ID, a zero byte and
publisher GUID (audio URL string when absent). Reject cross-show IDs.

Freeze the additional approved facts in UTF-8 `episode-facts.jsonl`. Each row has
`showID,feed,captured,sha256,publisher` for provenance (catalog feed, UTC day,
source hash and public episode reference), optional `published` and, only
for listed targets, `id,audioURL,duration`. Require one matching fact per
target. Check capture hashes when freezing. Reject unsafe URLs, stale inputs,
conflicting facts and attempts to restore withheld listings. Apply the same
public HTTPS checks as for ordinary enclosures. Keep withheld URLs private.

Preserve starter JSON `format: 1`, `captured` (latest UTC YYYY-MM-DD) and
`episodes`. Each entry has `id,showID,audioURL,title,summary,duration` and
optional `published` (Unix seconds). Use seconds for duration, zero if unknown,
empty summaries and the reviewed label as title for every match, including
overlap. Keep ordinary generated titles elsewhere. Bundle no recordings,
publisher prose, private captures or listener state. Keep the 512 KiB limit.

For the new path use generator version 2. Hash exact bytes including final
newlines, with lowercase SHA-256 hex. Extend the starter manifest with
`generatorVersion,episodeReviewSHA256,episodeFactsSHA256` for the version,
ledger and additional facts. Keep `catalogSHA256,frozenSHA256,outputSHA256`
for catalog, ordinary frozen extract and starter seed. Include those input
hashes and the version in discussion revision inputs, naming `outputSHA256`
there `starterSHA256`. Also include `snapshotDate,sourceSHA256,reviewSHA256`
for the discussion day, capture and show ledger, and `parserVersion: 2`.
Compute `revision` with the discussion builder's existing sorted compact
UTF-8 JSON encoding and newline. Record the seed digest separately in the
discussion manifest. A certainty-only change must change the revision.
Leave legacy generation byte-identical when there is no episode review.

## Alternatives considered

Refresh-only discovery cannot support offline queuing. Replacing a recent
listing would shrink the ordinary selection for the most discussed shows.

## Consequences

Count source spans, released associations, distinct targets and added listings
separately. Rebuild twice offline and compare bytes. Obtain fresh maintainer
approval for the exact resources and manifests before updating release pins.
The design and individual review rows cannot authorize a new distribution.
