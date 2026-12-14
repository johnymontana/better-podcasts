---
type: adr
area: discovery
date: 2026-12-14
name: 0016-local-answers
status: proposed
tags:
  - offline
  - privacy
  - search
title: Ask the installed on-device model only with listener consent
REFERENCES:
  - "[[adr/0009-discussion]]"
  - "[[adr/0011-offline-mode]]"
  - "[[adr/0012-local-text-search]]"
---

# 0016: Ask the installed on-device model only with listener consent

## Context

A listener may want local evidence without spending battery on generation.
Apple Intelligence, device eligibility, locale support and installed assets
can change independently of a listener's choice, speech and semantic search.

## Decision

Default answers to off, including on upgrade. Persist a single preference
per library for Search and Settings. While off, skip the adapter entirely
and suppress all generated results. While on, report readiness separately
and check again upon returning to the foreground and before each request.
Show the local results of [ADR-0012](./0012-local-text-search.md) first.
Require an explicit action for each generation, even after an interruption.

On iOS 26 and later use only Foundation Models' SystemLanguageModel.default
with eligible hardware, Apple Intelligence enabled, a ready model and a
supported locale. Never request assets or fall back to a remote provider.
This applies both online and in [ADR-0011](./0011-offline-mode.md) Offline
mode. Apple manages its own installed assets. Keep the iOS 17 baseline.

Keep each session in memory. Never log prompts or responses, persist answers
or share a session across questions. Treat inputs and output as untrusted.
Offer no tools, write access or generated navigation. Keep the reviewed
source available under [ADR-0009](./0009-discussion.md). Only display
material that can be checked against current local evidence.

Let listeners cancel without losing search results. Cancel and clear output
on opt-out, source or query change and backgrounding. Discard late responses,
including after re-enabling. Refusals, interruptions and missing evidence
leave ordinary search, source links, playback and playlist editing available.

## Alternatives considered

Automatic generation on each keystroke spends energy on unfinished queries.
A remote fallback exposes local interests and requires connectivity.
Caching generated text on disk increases the risk of showing withdrawn
information after a preference or review change.

## Consequences

No library migration is required. Some devices and searches will have only
local matches. Exercise readiness transitions, refusal and delayed completion
with injected models. Repeat on eligible and ineligible devices with network
monitoring and check focus and announcements while using VoiceOver.
