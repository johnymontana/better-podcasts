---
type: adr
area: discovery
date: 2026-12-15
name: 0031-reviewed-episode-evidence
status: accepted
tags:
  - hacker-news
  - offline
  - relate
title: Separate reviewed episode associations from confirmed links
REFERENCES:
  - "[[adr/0002-discussion-catalog]]"
  - "[[adr/0009-discussion]]"
SUPERSEDES:
  - "[[adr/0009-discussion]]"
---

# 0031: Separate reviewed episode associations from confirmed links

## Context

The [approved D2 design](../../docs/design/hn-episode-mentions/design.md)
distinguishes a real publisher episode from a claim that a post names it.
A reply may need its parent, or one clue may fit several episodes.

## Decision

Keep the tree, contributor numbers, show review and revision ownership of
[ADR-0009](./0009-discussion.md). Keep shows within
[ADR-0002](./0002-discussion-catalog.md). Review every position in the same
capture. Record coverage and exclusions apart from show classifications.

In each revision use a separate UTF-8 `episode-review.csv`. The key is
`sourceSHA256,post,start,end,candidate`. Use the capture digest, integer item ID,
zero-based half-open Unicode code point offsets in HTML-unescaped item text
(including markup) and a nonempty candidate key unique within the span.
Each row also has the following columns. Empty cells mean absent.

- `show` is the catalog ID string. `method` is `url`, `name`, `number`, `guest`,
  `topic` or `reply`. Supply `parent` (integer) for any dependency, always for
  `reply`. Require a present, attributed source and, if used, its present
  direct parent with an approved show mention for that show. Withdraw dependent
  evidence when either fails. The source needs its own independent review.
- `status` is `candidate`, `quarantine` or `approved`. Require a review `reason`.
  Only approved rows with identity and distribution checked can enter a seed.
  Unresolved rows may omit target details. Exclude unsupported guesses.
- Require `publisher`, an approved public HTTPS reference specific to the
  episode, and `label`, a short independently written and reviewed topic label.
  `certainty` is `confirmed` or `possible`. The latter requires a short reviewed
  `explanation` fit for display. `listing` is `listed` (require `episodeID` from
  the production parser) or `unavailable` (record the exclusion in `reason`).
  Keep any known ID for an unavailable listing in review only.

Discussion JSON `format: 2` adds `catalogSHA256`, `starterSHA256` and
an `episodeMentions` array to `revision,story,authorCount,posts,mentions`. Emit
`post,start,end,show,publisher,label,certainty,listing` plus `parent` if used,
`explanation` for possible, `episodeID` for listed and optional Unix seconds
`published` when known. Omit absent keys. Reject conflicting decisions for
one post and target. Collapse repeats to the earliest span. Order by post
preorder, start, then ID (publisher for unavailable) and end. Keep one label
and listing decision per target. Never release raw text, usernames or reasons.

Only confirmed listed evidence creates `Post-[:VERIFIED_FOR]->Podcast` with
episode ID and publisher. Resolve `Post-[:REFERS_TO]->Episode` only for the
exact readable ID under that show. Store possible and unavailable evidence
separately under its discussion revision. Neither can create these edges,
a claim of confirmed episode identity or an extra endorsement.

## Alternatives considered

Sharing verified edges would allow existing queries to turn uncertainty
into fact. Matching similar titles can link unrelated recordings.

## Consequences

Absent format and new fields retain legacy behavior. Missing `references`
means none. Keep legacy verified references and exact-ID resolution, ignore
unverified ones and reject mixed or unknown formats. Test withdrawals, duplicate
spans and conflicting sources. Design approval grants no distribution rights.
