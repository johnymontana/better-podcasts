---
type: adr
area: discovery
date: 2026-12-14
name: 0017-guest-credits
status: accepted
tags:
  - feeds
  - identity
  - offline
  - relate
title: Count explicit episode guests across distinct followed shows
REFERENCES:
  - "[[adr/0003-on-device-library]]"
  - "[[adr/0008-feed-refresh]]"
  - "[[adr/0012-local-text-search]]"
---

# 0017: Count explicit episode guests across distinct followed shows

## Context

The first 114 sampled episodes had no explicit guest roles. A creator can
also appear as a guest elsewhere. Several people can share a name. Listeners
need to check each appearance locally, even after a publisher correction.

## Decision

Accept direct episode [Podcast Namespace person](https://podcasting2.org/docs/podcast-namespace/tags/person)
credits with an explicit case-insensitive guest role. Keep channel credits
separate. A missing role defaults to host. Never infer a guest from a
description, byline, image or channel credit. Retain the publisher's name,
role spelling, identifiers, links and other attributes as evidence. Treat
them as data and make no requests to resolve a person.

Use an exact, absolute HTTPS person identifier or profile URL with a path
as the cross-show key. Reject credentials, fragments and queries. Keep
opaque IDs scoped to their publisher. A reviewed mapping can join source
keys to one canonical profile at read time. Never join on names alone.
Withhold unresolved credits and conflicting identities. Count each episode
once per person and require at least two distinct followed show IDs.

Store role-bearing FEATURES links to Person in the shared graph from
[ADR-0003](./0003-on-device-library.md). Replace a corrected episode's
credits in the feed transaction from [ADR-0008](./0008-feed-refresh.md),
including a change to zero credits. Preserve omitted, retained episodes
on short feeds. Existing libraries start with unknown coverage until the
publisher returns content. Failures and conditional responses preserve
the last evidence.

Library and Search share the followed-show query, independent of the
text index from [ADR-0012](./0012-local-text-search.md). Show how many
cached episodes have a resolved guest and link each result to the
supporting episodes. Recompute on follow and feed changes.

## Alternatives considered

Matching names or extracting them from notes would increase apparent
coverage at the cost of false credits. Online profile lookup would reveal
interests and make verification depend on a connection.

## Consequences

Profile changes can split one guest until review. Coverage can remain
empty. Hide the spotlight in that case and explain the gap in Library.
Test duplicates, aliases, namesakes, missing roles, corrections and
unfollows against a reopened library with local feeds.
