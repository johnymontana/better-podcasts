---
type: adr
area: discovery
date: 2026-12-14
name: 0027-transcript-passages
status: accepted
tags:
  - offline
  - playback
  - relate
  - search
  - transcripts
title: Anchor search results to saved text and play only its verified local cues
REFERENCES:
  - "[[adr/0013-confirmed-playback]]"
  - "[[adr/0015-episode-eligibility]]"
  - "[[adr/0019-note-passages]]"
  - "[[adr/0022-local-embeddings]]"
  - "[[adr/0023-publisher-transcripts]]"
---

# 0027: Anchor search results to saved text and play only its verified local cues

## Context

An excerpt may span subtitles, overlap another match or repeat in an ad.
The listener can replace either file after opening Search. A timestamp in
the old document can lead to a different conversation in the new audio.

## Decision

Keep the verified file from [ADR-0023](./0023-publisher-transcripts.md)
as the source. Derive bounded Passage nodes under the shared budget of
[ADR-0019](./0019-note-passages.md). Prefer selected downloads. Store
the episode, revision, ordinal, language, normalized hash, text offsets and
optional half-open millisecond bounds. Measure UTF-16 offsets in parsed cue
text with one separator per cue. Aim for overlapping 30–60 second windows
ending on a sentence. Keep short tails and never interpolate cue times.

Commit progress with each batch. Scope publication to a saved revision.
Remove old passages and dependent vectors with the source pointer change.
Use [ADR-0015](./0015-episode-eligibility.md) for eligibility. Literal
matching works without audio or a model. Evaluate vectors only with an
explicit compatible provider under [ADR-0022](./0022-local-embeddings.md).

Open the reader at the matching text. Playback requires a separate tap.
Recheck the document revision and cue, precise local duration and verified
audio digest. Send only the matching local file and original cue start to
[ADR-0013](./0013-confirmed-playback.md). An absent or changed file never
falls back to streaming. Unknown or conflicting timing allows reading only.

## Alternatives considered

A window start can precede the relevant sentence by nearly a minute.
Trusting an episode ID or duration allows dynamic ad insertions to move a
cue undetected. Persisting the full document in the graph increases memory
even for episodes outside the search budget.

## Consequences

Old libraries can derive the index from saved files. A bounded index can
cover only part of a long document. Reading still works beyond the budget.
Check Unicode highlights, overlapping cues, interrupted reindexing and
deletion on reopen. Test equal-length audio replacements, missing files
and offline queue preservation before relying on jumps.
