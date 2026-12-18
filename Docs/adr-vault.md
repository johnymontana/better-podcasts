# Architecture decision records

The [Related Podcasts decision log](adr/) is ordinary Markdown. Each file is one
decision and one `:adr` node. [The committed ontology](ontology.yaml) gives
Relate the filename key, indexes and relationship types. Git carries the history.
The app's [listening library](adr/0003-on-device-library.md) uses a separate
Relate database, `BetterPodcasts.rl`. Keep vault queries on `Docs` and use
temporary stores for app tests.

## Current decisions

Of the 38 records, **34 are accepted** and **four have successors**. Start with
the decision for the behavior you intend to change. The [release reviews](Delivery.md#evidence-and-sign-off)
track hardware evidence and which optional capabilities can ship.

| Area | Decision number and subject |
| --- | --- |
| Catalog and evidence | [0002 Show eligibility](adr/0002-discussion-catalog.md) · [0031 Episode evidence](adr/0031-reviewed-episode-evidence.md) · [0032 Starter listings](adr/0032-mentioned-episode-listings.md) · [0033 Joint publication](adr/0033-joint-publication.md) · [0034 Retention](adr/0034-reviewed-episode-retention.md) |
| Library and recovery | [0003 On-device graph](adr/0003-on-device-library.md) · [0004 Migration](adr/0004-library-migration.md) · [0037 Schema checkpoints](adr/0037-schema-publication.md) · [0038 Transfer identity](adr/0038-transfer-recovery.md) |
| Offline listening | [0006 Media manifest](adr/0006-media-manifest.md) · [0011 Offline mode](adr/0011-offline-mode.md) · [0014 Trip pins](adr/0014-trip-pins.md) · [0020 Artwork](adr/0020-offline-artwork.md) |
| Playback and mixes | [0013 Confirmed playback](adr/0013-confirmed-playback.md) · [0015 Eligibility](adr/0015-episode-eligibility.md) · [0018 Player controls](adr/0018-player-controls.md) · [0021 Time limits](adr/0021-time-limited-mixes.md) |
| Search and discovery | [0010 Topics](adr/0010-reviewed-topics.md) · [0012 Text search](adr/0012-local-text-search.md) · [0019 Note passages](adr/0019-note-passages.md) · [0025 Intents](adr/0025-search-intents.md) · [0026 Similar episodes](adr/0026-similar-episodes.md) |
| Transcripts and guests | [0017 Guest credits](adr/0017-guest-credits.md) · [0023 Publisher transcripts](adr/0023-publisher-transcripts.md) · [0027 Passages](adr/0027-transcript-passages.md) · [0028 Local speech](adr/0028-local-speech.md) |
| Ranking and answers | [0016 Local answers](adr/0016-local-answers.md) · [0022 Embeddings](adr/0022-local-embeddings.md) · [0024 Hybrid retrieval](adr/0024-hybrid-retrieval.md) · [0029 Citations](adr/0029-answer-citations.md) · [0030 Summary cache](adr/0030-summary-cache.md) |
| Engineering and research | [0001 Decision log](adr/0001-markdown-decision-log.md) · [0035 Independent research graph](adr/0035-hn-research-graph.md) · [0036 Evidence revisions](adr/0036-hn-evidence-revisions.md) |

### Replacements

| Earlier decision | Current decision | What changed |
| --- | --- | --- |
| [0005 Starter catalog](adr/0005-starter-catalog.md) | [0032 Mentioned episodes](adr/0032-mentioned-episode-listings.md) | Include reviewed episodes beyond the newest listings. |
| [0007 Episode pages](adr/0007-episode-pages.md) | [0033 Joint publication](adr/0033-joint-publication.md) | Publish the starter and its supporting discussion together. |
| [0008 Feed refresh](adr/0008-feed-refresh.md) | [0034 Retention](adr/0034-reviewed-episode-retention.md) | Keep active reviewed listings through a publisher refresh. |
| [0009 Discussion](adr/0009-discussion.md) | [0031 Episode evidence](adr/0031-reviewed-episode-evidence.md) | Track certainty and availability for each episode association. |

## Find a decision

Run these from the repository root with the [Relate 1.6.0 CLI](https://github.com/relatedb/relate/releases/tag/v1.6.0).
Use the vault root `Docs` so the ontology and `adr/` links resolve. `--load`
creates a temporary in-memory view. `-d Docs --read-only` also works. Never
open `Docs` for writing with Relate. Change the files with a text editor and
query again. If the CLI is missing, read the Markdown until it is available.

```sh
# Check technical decision status across the vault.
relate --load Docs --mode table \
  'MATCH (a:adr) RETURN a.status AS status, count(a) AS decisions ORDER BY status'

# Find the current contract in an area.
relate --load Docs --mode table --param 'area="library"' --param 'state="accepted"' \
  'MATCH (a:adr) WHERE a.area = $area AND a.status = $state
   RETURN a.name, a.title ORDER BY a.name DESC LIMIT 20'

# Find decisions by topic.
relate --load Docs --mode table --param 'tag="relate"' \
  'MATCH (a:adr) WHERE $tag IN a.tags RETURN a.name, a.status ORDER BY a.name LIMIT 20'

# Search the rationale. Use adr_title for titles.
relate --load Docs --mode table --param 'q="playlist"' \
  'CALL db.index.fulltext.queryNodes("adr_body", $q) YIELD node, score
   RETURN node.name, node.status, score ORDER BY score DESC LIMIT 10'

# Find decisions depending on the catalog.
relate --load Docs --mode table --param 'key="0002-discussion-catalog"' \
  'MATCH (a:adr)-[:REFERENCES]->(b:adr {name: $key})
   RETURN a.name, a.status ORDER BY a.name LIMIT 20'

# Follow replacements to the current decision.
relate --load Docs --mode table --param 'state="accepted"' \
  'MATCH (current:adr)-[:SUPERSEDES*]->(old:adr) WHERE current.status = $state
   RETURN old.name, current.name ORDER BY old.name LIMIT 20'
```

## Write a record

1. Search for prior decisions first. Use the [criteria in AGENTS.md](../AGENTS.md#before-changing-a-contract).
   Record one durable choice and the reasons for it. Keep task lists, implementation
   details and experiments in their own documents.
2. Draft before coding. For an architectural change, include constraints such as
   offline operation, battery use, storage, compatibility and privacy where relevant.
   Describe a concrete alternative and why it loses. Explain consequences for existing
   libraries, recovery and verification. Aim for 80 lines or fewer.
3. Assign a number when ready to add the file. On a branch current with `main`,
   take the highest four-digit prefix in the query below and add one. Never reuse
   an assigned number. Check again after integrating upstream changes. If two
   drafts collide, renumber only the unmerged one and update links and edges.
4. Save as `Docs/adr/NNNN-short-kebab-slug.md`. Copy the template and replace
   its placeholders. The filename stem, `name` and number in the heading must agree.
5. Run `python3 scripts/check_adrs.py`. Review the diff for decision history and
   public suitability. Keep credentials, personal names, listening data, private
   discussions and internal tracker references out of the public record.

```sh
relate --load Docs --mode table \
  'MATCH (a:adr) RETURN a.name AS name ORDER BY name DESC LIMIT 1'
```

### Template

```markdown
---
type: adr
area: library
date: YYYY-MM-DD
name: NNNN-short-kebab-slug
status: proposed
tags:
  - persistence
title: State the choice in one line
---

# NNNN: State the choice in one line

## Context

What problem and constraints force a decision?

## Decision

What contract will the app or project uphold?

## Alternatives considered

Which credible alternative did we reject and why?

## Consequences

What improves, what costs more and how will we verify or recover?
```

- Start with `type: adr`, then sorted property keys, then sorted relationship
  keys. Put the date of the record and its status in frontmatter only. Quote
  titles containing YAML punctuation. Omit empty optional fields.
- Choose one `area` from `catalog`, `discovery`, `engineering`, `interface`,
  `library`, `offline` or `playback`. Choose sorted, unique lowercase kebab-case
  `tags`. Reuse existing terms where possible.
- Use `[ADR-0002](./0002-discussion-catalog.md)` for a citation inside an ADR and
  list the same target in `REFERENCES`. The link works on GitHub. The frontmatter
  creates the graph edge. Use extensionless vault paths, sorted and unique per
  relationship. For example, the [library decision](adr/0003-on-device-library.md)
  includes the following block after its title property.

```yaml
REFERENCES:
  - "[[adr/0002-discussion-catalog]]"
```

## Review and replace

The first 30 decisions established the player’s original contracts. The [implementation review](https://github.com/johnymontana/better-podcasts/pull/43)
and [acceptance change](https://github.com/johnymontana/better-podcasts/commit/1e61ba776022f66a803d4a0660fc755a828ee630)
record technical agreement on 0004–0030. For example, [ADR-0028](adr/0028-local-speech.md)
accepts a Debug evaluation while individual and bulk speech stay off for release.
Record device evidence and approval in the [release reviews](Delivery.md#evidence-and-sign-off).

The [approved D1, D2 and L1 design](../docs/design/hn-episode-mentions/design.md)
at `165ac50` governs ADRs 0031–0034. They replace 0009, 0005, 0007 and 0008
respectively for episode evidence, listing selection, joint publication and
retention. The [catalog approval](../Data/Discussion/2026-12-15/Review.md)
covers distribution of the exact reviewed data separately.

[PR #63](https://github.com/johnymontana/better-podcasts/pull/63) introduced the
[research graph](../HNPodcastGraph/README.md) governed by 0035 and 0036. Its
source material stays outside the app. [PR #70](https://github.com/johnymontana/better-podcasts/pull/70)
added 0037 and 0038 for interrupted upgrades and background transfers. See
[open recovery work](Delivery.md#download-recovery) for remaining retry cases.

- **Proposed** (`proposed`) is open for discussion. It can land as documentation
  ahead of implementation. Cite a possible predecessor via `REFERENCES` only.
- **Accepted** (`accepted`) records an agreed decision. Cite the direct project
  decision or implementation review in the PR. Update the status before or
  alongside the implementation merge. Preserve the original reasoning.
- **Superseded** (`superseded`) preserves history. On acceptance of a replacement,
  retain its `REFERENCES` entry and add a `SUPERSEDES` block with the same
  predecessor target. The arrow points from new to old. In the old file change
  `status`, add the successor to `REFERENCES` and append a `## Later references`
  section linking forward. Use an optional `status_note` for remaining scope.
  Keep the old ID, date and original sections intact. Ordinary citations need
  no reciprocal edits.

The checker uses Python 3 and the Relate CLI. It checks the loaded graph against
the files, IDs, metadata, section structure, citations and replacement links.
Reviewers check agreement, historical immutability, source accuracy and privacy.
Review changes to `ontology.yaml` as schema changes since each load applies them.

## Adaptation from Relate

This process follows Relate's [decision policy](https://github.com/relatedb/relate/blob/v1.6.0/AGENTS.md#1-decision-log),
[authoring guide](https://github.com/relatedb/relate/blob/v1.6.0/docs/adr-vault.md),
[Markdown vault design](https://github.com/relatedb/relate/blob/v1.6.0/docs/adr/0621-adr-markdown-vault.md),
[committed ontology](https://github.com/relatedb/relate/blob/v1.6.0/docs/adr/0649-vault-committed-ontology-file.md)
and [read-only loading](https://github.com/relatedb/relate/blob/v1.6.0/docs/adr/0807-read-only-unbootstrapped-markdown-vault-load.md).
Related Podcasts uses app-specific areas, local numbering and a local validation
command. Relate's remote mint branch, claim hashes and engine-specific review
rules stay upstream. See [our rationale](adr/0001-markdown-decision-log.md).
