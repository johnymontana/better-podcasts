# Architecture decision records

The [Related Podcasts decision log](adr/) is ordinary Markdown. Each file is one
decision and one `:adr` node. [The committed ontology](ontology.yaml) gives
Relate the filename key, indexes and relationship types. Git carries the history.
The app's [listening library](adr/0003-on-device-library.md) uses a separate
Relate database, `BetterPodcasts.rl`. Keep vault queries on `Docs` and use
temporary stores for app tests.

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

The project accepted ADRs 0001–0030. The [implementation review](https://github.com/johnymontana/better-podcasts/pull/43)
and [acceptance change](https://github.com/johnymontana/better-podcasts/commit/1e61ba776022f66a803d4a0660fc755a828ee630)
record technical agreement on 0004–0030. For example, [ADR-0028](adr/0028-local-speech.md)
accepts a Debug evaluation while individual and bulk speech stay off for release.
Record device evidence and approval in the [release reviews](Delivery.md#evidence-and-sign-off).

The [approved D1, D2 and L1 design](../docs/design/hn-episode-mentions/design.md)
at `165ac50` governs ADRs 0031–0034. They replace 0009, 0005, 0007 and 0008
respectively for episode evidence, listing selection, joint publication and
retention. The [catalog approval](../Data/Discussion/2026-12-15/Review.md)
covers distribution of the exact reviewed data separately.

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
