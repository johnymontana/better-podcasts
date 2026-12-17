---
type: adr
area: catalog
date: 2026-12-14
name: 0005-starter-catalog
status: superseded
status_note: Retain ordinary selection and safety checks. Extend coverage for reviewed episodes.
tags:
  - offline
  - rss
title: Build the first episode listings from a dated public feed snapshot
REFERENCES:
  - "[[adr/0002-discussion-catalog]]"
  - "[[adr/0003-on-device-library]]"
  - "[[adr/0032-mentioned-episode-listings]]"
---

# 0005: Build the first episode listings from a dated public feed snapshot

## Context

A listener who installs the app without connectivity can see shows but
cannot see any of their episodes until a publisher responds. Feed text and
artwork may carry distribution restrictions. Public enclosures can change.

## Decision

Use the reviewed feeds from [ADR-0002](./0002-discussion-catalog.md).
Take up to three eligible listings per show in production parser order,
using the same show-scoped GUID or enclosure identity as a live refresh.
Keep the HTTPS enclosure, publication time when known and duration.
Use an independently generated label, empty summary and existing artwork
placeholder unless the corresponding material has distribution approval.

Version the format and record the capture date, source hashes, omissions
and output digest. Review the public subset and exceptions before bundling.
Never package feed archives, credentials or audio. A listing says nothing
about a local file or whether the publisher will still serve that URL.

## Alternatives considered

Fetching all feeds on launch requires connectivity and imposes hundreds
of requests on each installation. Shipping complete feeds increases the
download size and redistributes text we may have no permission to include.

## Consequences

Release preparation requires a separate capture and review. Rebuild the
candidate offline from frozen inputs and compare bytes before promotion.
Withdraw or replace an invalid candidate. Importers must protect newer
metadata and listening state under [ADR-0003](./0003-on-device-library.md)
and tolerate missing listings while retaining access to the local library.

## Later references

[ADR-0032](./0032-mentioned-episode-listings.md)
preserves the ordinary selection and adds approved listings by exact episode ID.
