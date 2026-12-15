---
type: adr
area: offline
date: 2026-12-14
name: 0028-local-speech
status: accepted
tags:
  - downloads
  - offline
  - persistence
  - speech
  - transcripts
title: Transcribe one verified download with installed speech assets
REFERENCES:
  - "[[adr/0006-media-manifest]]"
  - "[[adr/0011-offline-mode]]"
  - "[[adr/0019-note-passages]]"
  - "[[adr/0023-publisher-transcripts]]"
  - "[[adr/0027-transcript-passages]]"
---

# 0028: Transcribe one verified download with installed speech assets

## Context

Some publishers offer no usable text. A traveler may lose connectivity,
language assets or execution time while preparing a download. A replacement
recording can have different timing even when its duration stays the same.

## Decision

Evaluate one explicit job for a selected download without usable text in
Debug builds. Keep individual and bulk offers off by default until separate
hardware reviews approve each use.

Use SpeechAnalyzer and SpeechTranscriber on iOS 26 and later. Check device support,
the requested locale and AssetInventory at start and resume independently
of Apple Intelligence. Only an explicit install during connected preparation
may request system language assets through [ADR-0011](./0011-offline-mode.md).
iOS manages shared assets and may remove them. Never upload audio or text,
record the microphone or log recognition results. Keep playback, notes,
chapters and saved text available without the model.

Use the verified local file and digest from [ADR-0006](./0006-media-manifest.md).
Run speech as a resumable stage under [ADR-0019](./0019-note-passages.md).
Keep a bounded, backup-excluded draft with the audio digest, locale and final
millisecond boundaries. Ignore provisional results and repeated boundary
text. Pause under pressure or interruption. Resume on request with matching
inputs only. A canceled job cannot replace a saved document or edit Up Next.

Publish complete, labeled local text through the file and pointer contract of
[ADR-0023](./0023-publisher-transcripts.md). The exact analyzed audio digest
is timing evidence. Index and recheck it under
[ADR-0027](./0027-transcript-passages.md). A changed recording invalidates
the old resume point and timing. The listener can still read saved text.

## Alternatives considered

Server recognition would disclose listening material and fail offline.
Automatic installation could spend cellular data without consent. Saving
provisional phrases could expose incomplete or repeated passages in search.

## Consequences

Existing libraries need no conversion. Interrupted drafts take extra disk
space. Test duplicate boundaries, cancellation, asset loss, same-duration
audio replacement and disconnected resume. Check battery, duration, storage
and recognition quality on hardware before considering bulk transcription.
