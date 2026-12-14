---
type: adr
area: catalog
date: 2026-12-14
name: 0002-discussion-catalog
status: accepted
tags:
  - hacker-news
  - rss
title: Limit the catalog to shows mentioned in one Ask HN discussion
---

# 0002: Limit the catalog to shows mentioned in one Ask HN discussion

## Context

The reason to browse Better Podcasts is to explore what people mentioned
in [a specific discussion](https://news.ycombinator.com/item?id=50876124).
A show name can be ambiguous, a publisher can change its feed and a
reply can refer to a show by a nickname.

## Decision

Ship a reviewed catalog with a stable ID, a source item in that discussion
and a verified public audio feed for each show. Both the original post and
nested replies qualify. Use directories to resolve a mention. Let publishers
supply new episodes for those shows. Admit a new show only through a
reviewed catalog update.

## Alternatives considered

- Open directory search would admit shows without discussion evidence.
- Rebuilding the catalog from comments at launch would require a network
  connection and repeat ambiguous title matching on every device.

## Consequences

The catalog can be browsed before the first feed refresh. Some mentions
remain unresolved and new comments require a catalog update. A source
link establishes that a show was mentioned. A recommendation needs
additional evidence about the author's opinion.
