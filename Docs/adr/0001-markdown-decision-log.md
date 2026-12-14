---
type: adr
area: engineering
date: 2026-12-14
name: 0001-markdown-decision-log
status: accepted
tags:
  - adr-process
  - relate
title: Keep architecture decisions in a Relate Markdown vault
---

# 0001: Keep architecture decisions in a Relate Markdown vault

## Context

A decision about a listening library can outlive the code that implements
it. Contributors need to find the reasoning, determine what still applies
and review changes alongside the app. That history should travel with a
checkout and remain readable offline.

## Decision

Store one public Markdown record per decision. The files in `Docs/adr/`
are authoritative. Relate reads their frontmatter and relationships
using the ontology at the root of `Docs/`. The app ships neither the
decision log nor its schema.

Write the record before changing a contract. A proposal may land on its
own. Its implementation can land once the decision is accepted, including
in the same change. Preserve accepted reasoning and record a replacement
in a new, linked decision.

Allocate four-digit IDs locally at the end of drafting. Keep assigned
numbers stable after merge. Check uniqueness again against the latest
main branch before merging.

## Alternatives considered

- A prose index requires contributors to synchronize a second copy of
  the metadata and makes it easy to miss a replacement.
- A remote ledger for claims coordinates many concurrent authors, but
  introduces a network dependency for occasional decisions in this project.
- Keeping decision records in the app database would couple development
  history to shipped library migrations.

## Consequences

A checkout supports review with a text editor and graph queries with
the Relate CLI. Authors maintain both a readable link and a graph edge.
Concurrent drafts can pick the same number. The later change must
renumber its unmerged draft and fix its links.
