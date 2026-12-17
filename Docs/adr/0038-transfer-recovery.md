---
type: adr
area: offline
date: 2026-12-16
name: 0038-transfer-recovery
status: proposed
tags:
  - downloads
  - offline
  - persistence
title: Keep a transfer's identity with the audio until its manifest commits
REFERENCES:
  - "[[adr/0004-library-migration]]"
  - "[[adr/0006-media-manifest]]"
  - "[[adr/0014-trip-pins]]"
---

# 0038: Keep a transfer's identity with the audio until its manifest commits

## Context

A legacy background transfer can complete before the library opens. The
episode might have no listening record or download manifest. If iOS ends
the process while the library is unavailable, or after a verified file
move but before the first Relate write, a filename cannot reconstruct
the episode. A saved episode can also have a staged transfer waiting for
an inaccessible destination.

## Decision

Attach the episode metadata and system task identifier to the audio in
a versioned, app-specific extended attribute before accepting the temporary
file into the private, backup-excluded downloads directory. Keep the
attribute across the rename. Retire it after the manifest commits. It
contains no listening state, pins or authorization to start a request.

At reconciliation, respect the current manifest, cancellations and live
tasks first. Recover staged and already moved files against their exact
episode and task identity before considering unmarked files. When no
owner exists, check the highest task ID first across queued completions
and files found on disk. Only rejected audio permits fallback. A blocked
stage retains its claim to a retry. Do not infer a conflicting transfer
from the destination. Publish the stored episode and any retired show
needed for playback with the launch snapshot. Preserve publisher
metadata and listener edits under
[ADR-0004](./0004-library-migration.md). Apply the verification rules of
[ADR-0006](./0006-media-manifest.md) before adopting legacy audio and the
pin rules of [ADR-0014](./0014-trip-pins.md) when a manifest exists.

Removing the last pin revokes playback and task ownership immediately.
Keep the previous audio stamp in the unpinned, missing manifest until
cleanup confirms that the matching file is gone. Retry cleanup after an
interruption or device unlock. A replacement with a different stamp must
survive cleanup.

## Alternatives considered

An in-memory queue cannot survive termination. A separate metadata file
requires its own cleanup and can outlive the audio it identifies. Writing
only to Relate cannot cover a callback delivered while opening it fails.

## Consequences

Existing libraries and previously committed audio require no migration.
Files predating the attribute still use existing episode and task records.
Recovery cannot reconstruct an orphan that already lacks both. Metadata
must remain local, and a recovery hint alone never makes audio playable.
Test fresh launches before and after the move, including blocked
destinations, cancellation, and repeated offline reopen. Verify file
protection and background delivery on a physical device.
