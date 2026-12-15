---
type: adr
area: discovery
date: 2026-12-14
name: 0030-summary-cache
status: accepted
tags:
  - offline
  - privacy
  - search
title: Reuse verified discussion selections without keeping questions
REFERENCES:
  - "[[adr/0016-local-answers]]"
  - "[[adr/0025-search-intents]]"
  - "[[adr/0029-answer-citations]]"
---

# 0030: Reuse verified discussion selections without keeping questions

## Context

Someone listening to a download may ask why a show was recommended
several times. Repeating inference competes for power and memory. An
answer history would reveal interests and could retain withdrawn material.

## Decision

For the standard, unfiltered show question, select a representative
excerpt from reviewed discussion with a fixed prompt. Cache only a
reference to that selection. Bind it to the show, ordered post IDs,
source hashes and revision, model variant, OS build, prompt version and
locale. Recheck the original evidence on every hit and before publishing
under [ADR-0029](./0029-answer-citations.md). Purge invalid entries.
Keep the index small, separate per library, excluded from backup and
disposable under storage pressure. Offer Clear summaries in Settings.

Keep [ADR-0016](./0016-local-answers.md) consent and in-memory sessions.
Never cache custom questions, personalized answers, transcript text,
listening state or [ADR-0025](./0025-search-intents.md) requests and
mixes. Do not log input or output.

For both answers and suggestions, bound elapsed time, input and response.
Count the prompt, instructions and schema when supported, and otherwise
use a conservative byte limit. On context overflow retry at most once
if excerpts can be removed. Preserve explicit constraints. Interrupt on
memory warning. Revoking or superseding a request prevents it from
publishing or writing back after a clear.

## Alternatives considered

Persisting model prose or full excerpts duplicates private data. Reusing
a selection across arbitrary questions about the same evidence can
misrepresent what the listener asked. Unbounded retries compete with
audio without guaranteeing useful output.

## Consequences

Only a small class of repeat requests benefits. Missing or damaged cache
files cause a fresh selection without a library migration. Check repeated
and withdrawn sources, revision changes, deadlines and races with local
doubles. Measure cold and warm calls during playback on eligible devices.
