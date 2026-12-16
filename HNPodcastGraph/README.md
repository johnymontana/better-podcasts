# Ask HN podcast graph

Build a local research graph of the story [Best podcasts of 2026?](https://news.ycombinator.com/item?id=50876124) and its replies. The year identifies the conversation. Episodes from any year can be mentioned. Each candidate retains its supporting span, competing interpretations, stance and publisher evidence. The finished `hn-podcasts-2026.rl` contains public text and handles. Keep it private.

Run all commands from this directory. You can copy this directory alone. No app checkout, catalog, existing research archive or database server is required.

## Check the pipeline with synthetic data

Use uv (tested with 0.11.29) and Python 3.13 (tested with 3.13.16). Allow uv to install Python if needed. The first sync needs access to the locked packages.

```sh
uv sync --locked
uv run --locked pytest -q tests/test_pipeline.py
```

The tests run real GraphRAG and Relate with synthetic HN, model, publisher and GDS responses. No credentials or Docker are needed. The worked example has nine positions including a deleted parent, two supporters of the same pair, one isolated show and two competing episode interpretations. To inspect a generated fixture, use a new temporary test directory. Pytest clears its base directory.

```sh
TEST_DIR=$(mktemp -d)
uv run --locked pytest -q tests/test_pipeline.py::test_resume_replay_and_move --basetemp "$TEST_DIR/check"
FILE="$TEST_DIR/check/test_resume_replay_and_move0/alone/hn-podcasts-2026.rl"
uv run --locked python -m hn_podcast_graph verify "$FILE"
```

## Prepare for a real run

A fresh run sends public post text, links and brief ancestor context to OpenAI through Neo4j GraphRAG. Author fields are omitted. The text itself may contain names. The pipeline also requests public metadata from the US Apple podcast directory and HTTPS publisher sites. No audio is downloaded. See the [publisher and identity rules](Resolution.md) for timeouts, redirects, evidence and selection thresholds.

Both a live build and frozen replay run Neo4j Community and GDS 2026.10.2 in a temporary local Docker instance. Start a local Docker daemon and pull the pinned image once. To exercise real GDS separately, run the second command.

```sh
docker pull neo4j:2026.10.2-community@sha256:eedb3acecd599df040cc3eef195f7b2bc723876b12dbef87de470989a3104bf0
uv run --locked pytest -q tests/test_gds_docker.py
```

The adapter starts a clean instance with an ephemeral loopback Bolt port, temporary credentials, no mounts and image pulling disabled. Only headline show IDs and weighted pairs enter Neo4j. It streams weakly connected components, weighted Leiden communities and exact unweighted betweenness by show ID, then drops the projection and stops the container. A missing result or a cleanup failure prevents replacement.

### Configure a paid run

Select a pinned OpenAI Chat Completions model that accepts strict structured output and 8,192 completion tokens. Check the applicable rates for your account first. Enter upper bounds in **USD per million tokens** and an explicit **USD cap for the entire run**. Use plain decimal amounts. The following prompts keep the key out of shell history. Use Bash or zsh.

```sh
printf 'OpenAI API key (hidden) '
read -r -s OPENAI_API_KEY
export OPENAI_API_KEY
printf '\nModel snapshot ID '
read -r MODEL
printf 'Maximum total USD '
read -r MAX_USD
printf 'Input USD per million tokens '
read -r INPUT_RATE
printf 'Output USD per million tokens '
read -r OUTPUT_RATE
```

Before every attempt the extractor reserves an upper bound from UTF-8 input bytes including schema and framing, plus the maximum output. It reconciles reported usage even on invalid responses. Calls interrupted or lacking reliable usage retain their reservation. The cap covers these debits across resumes and depends on the prices you enter. Confirm costs with the provider. Verification reports measured and reserved amounts separately.

### Capture and resume

Choose a **new** run directory for each fresh extraction. The name becomes the revision ID. Keep one process per revision. Use `runs/` (ignored by Git) or a private location outside your checkout.

```sh
RUN=runs/hn-2026-01
uv run --locked python -m hn_podcast_graph run "$RUN" \
  --model "$MODEL" --max-usd "$MAX_USD" \
  --input-usd-per-million "$INPUT_RATE" --output-usd-per-million "$OUTPUT_RATE"
```

The crawler starts at HN item 50876124, follows ordered children and checks the root again at the end. A change in the advertised count is recorded. A new root child at close or a structural inconsistency requires a fresh capture. A failed request or failed extraction blocks export. Deleted, dead, empty and null items remain explicit. An available post can have a successful extraction with zero mentions.

Resume an interrupted run in the **same directory** with the original settings. Saved responses and successful model windows are reused. The original run cap still applies. A budget too small to finish requires a new run with a sufficient cap. Publisher lookups are serial and fresh Apple queries are spaced at least 3.2 seconds apart. Failed and inconclusive publisher checks remain evidence. Only unambiguous publisher-backed matches enter headline results.

```sh
uv run --locked python -m hn_podcast_graph resume "$RUN" \
  --model "$MODEL" --max-usd "$MAX_USD" \
  --input-usd-per-million "$INPUT_RATE" --output-usd-per-million "$OUTPUT_RATE"
unset OPENAI_API_KEY
```

A rejected source span, link, ancestor or duplicate leaves the post incomplete. On the next resume, GraphRAG asks for exact visible words again and leaves URL fields empty. The resolver recovers links from the original anchor positions. If those instructions also fail, a further resume repeats the current window in its own message to separate quotable text from ancestor context. A final prompt variant provides the source words for exact spelling. The same source checks and budget apply throughout. Each attempt retains its own prompt digest in the private ledger. The portable graph reports attempt counts by prompt digest alongside the cost.

### Replay and compare

After `manifest.json` is frozen, replay requires the same locked environment and local Docker image. There are no new HN, model or publisher requests. You can also replay after a Docker failure. The commands below save a prior file for comparison after a successful first build.

```sh
FILE="$RUN/hn-podcasts-2026.rl"
cp "$FILE" "$RUN/before-replay.rl"
uv run --locked python -m hn_podcast_graph replay "$RUN"
uv run --locked python -m hn_podcast_graph compare "$RUN/before-replay.rl" "$FILE"
```

Comparison checks the digest of sorted logical source records including provenance, the exact projected IDs and weighted pairs, and the sets of show IDs in each component and community. Storage order and arbitrary partition numbers may change. Scores are compared per ID with relative tolerance 1e-9 and absolute tolerance 1e-12.

### Review missed mentions and corrections

The top-level `$RUN/manifest.json` seals the run. Keep the original
`$RUN/hn-podcasts-2026.rl` and `$RUN/resolve/revision.json` in place. Direct
resolver calls cannot update the saved choices. Use `replay --corrections`
to publish changes under [ADR 0036](../Docs/adr/0036-hn-evidence-revisions.md).

Plain replay must reproduce the original manifest. If publisher matching
has changed, plain replay can fail that check. Use a review to derive a
separate revision from the verified original, even for a resolver-only
comparison with empty additions and corrections.

To inspect alternatives locally, export `FILE` from the preceding example.

```sh
export FILE
uv run --locked python - <<'PY'
import os
from pathlib import Path
from hn_podcast_graph.pipeline import verify
from hn_podcast_graph.store import query

file = Path(os.environ["FILE"])
study = verify(file)
print("baseline_digest", study.evidence_digest)
print("capture_digest", study.capture.digest)
print("normalization", study.capture.normalization)
for row in query(file, """
    MATCH (p:Post)-[:HAS_MENTION]->(m:Mention)-[c:CANDIDATE]->(t)
    WHERE NOT c.headline
    RETURN p.hn_id AS hn, m.id AS mention_id, c.hypothesis_index AS choice,
           t.name AS target, c.status AS status ORDER BY hn, mention_id, choice
"""):
    print(row)
PY
```

Create `$RUN/review.json` privately. Replace the three placeholders with the values
above and use exact spans in normalized `Post.text`. This synthetic example assumes
post 9 says “Interview part one”. Offsets are zero-based Unicode code points,
excluding the end. Supply available ancestor IDs only when used. A show addition
uses `"kind":"show"` and can omit `show_hint`.

```json
{
  "baseline_digest": "REPLACE_WITH_ORIGINAL_EVIDENCE_DIGEST",
  "capture_digest": "REPLACE_WITH_CAPTURE_DIGEST",
  "normalization": "REPLACE_WITH_NORMALIZATION",
  "additions": [{
    "hn_id": 9,
    "reason": "The post names a specific episode omitted during extraction",
    "mention": {
      "start": 0, "end": 18, "quote": "Interview part one",
      "kind": "episode", "stance": "positive", "context_ids": [],
      "hypotheses": [{
        "name": "Interview part one", "show_hint": "Example",
        "confidence": 0.95, "method": "title", "reason": "Exact episode title"
      }]
    }
  }],
  "corrections": []
}
```

The legacy array below is also valid as the entire file or as the value of
`corrections`. Replace the placeholder with a real mention ID. Choose a
zero-based hypothesis index or `null` to exclude. Stance is optional.

```json
[{"mention_id":"mention:REPLACE_ME","hypothesis_index":0,"reason":"Publisher link identifies this show","stance":"positive"}]
```

```sh
unset OPENAI_API_KEY
export UV_OFFLINE=1
REVISED=$(uv run --locked python -m hn_podcast_graph replay "$RUN" --corrections "$RUN/review.json")
uv run --locked python -m hn_podcast_graph verify "$REVISED"
uv run --locked python -m hn_podcast_graph replay "$RUN" --corrections "$(dirname "$REVISED")/review.json"
```

Replay needs local Docker and the cached image. It verifies the baseline,
manifest, original extraction, cost and frozen publisher observations. It runs
matching once. A new lead without cached support stays provisional. Missing
required evidence stops publication. The revised file and normalized review
live under `revisions/<revision_digest>/`. Repeat the command using that saved
review to replace only that revision after verification. The pipeline converts
a legacy array into the equivalent review. Include all desired overrides.
An empty array `[]` publishes a separate result with no overrides and leaves
the original choices intact. Plain replay continues to target the original.
See [review rules](Resolution.md#reviewing-omissions) and [record keys](STAGES.md#review-provenance).

## What stays on disk

| Path in the private run directory | Contents |
| --- | --- |
| `plan.json` | Revision ID, model, budget, normalization, prompt and schema digests, Python and package versions |
| `capture/` | Raw HN observations, closing root and `manifest.json` with interval, discovered IDs, ordered children, offsets, discrepancies, errors and hashes |
| `extract/attempts.sqlite` | Model responses, cache keys, usage, reservations and failed attempts |
| `resolve/` | Frozen metadata responses and `revision.json` binding choices to the ordered extraction |
| `manifest.json` | Frozen base Capture properties including evidence and correction digests, counts and cost before GDS |
| `hn-podcasts-2026.rl` | Original graph, verification evidence, support paths and GDS results |
| `revisions/<revision_digest>/` | `review.json` and independently verified `hn-podcasts-2026.rl` |

Keep the directory for replay. No results are uploaded or committed automatically. The GraphRAG writer stages evidence in a temporary directory inside the run. The pipeline reads that closed Relate file to build the GDS projection. It adds metrics, closes the writer, moves the staged file alone to an empty directory and verifies it read-only before atomic replacement. A failed check leaves the prior export intact.

## Use the single file offline

After setup, move just the final file anywhere and set `FILE` to its path. Neither verification nor querying needs a network connection, credential, cache or running service.

```sh
export UV_OFFLINE=1
uv run --locked python -m hn_podcast_graph verify "$FILE"
```

### Read the findings

[Analysis.ipynb](Analysis.ipynb) contains the executed study. To rerun it with your own copy, select the file using an absolute path or one relative to this directory. The following updates the notebook in place. For a separate copy replace `--inplace` with `--output MyAnalysis.ipynb`.

```sh
unset OPENAI_API_KEY
export UV_OFFLINE=1
export HN_PODCAST_FILE="$FILE"
uv run --locked jupyter nbconvert --to notebook --execute --ExecutePreprocessor.timeout=240 --inplace Analysis.ipynb
```

The notebook checks the saved mention and pair totals against fresh queries. It recomputes the broader match set locally and reads the saved GDS results. Only clicking a source link needs network access.

#### December 15 review

The [executed notebook](Analysis.ipynb) uses a reviewed replay of the December 15, 2026 capture. Both passes used the same 519 available posts and 785 saved source records. The original extraction produced 1,029 spans and 1,261 hypotheses. Reported usage cost an estimated USD 1.115928, with USD 0.36702225 reserved for nine attempts with unknown usage. The review made no new requests.

| Selection | Spans | Shows | Episodes | Show endorsers | Show pairs |
|---|---:|---:|---:|---:|---:|
| Original headline | 190 | 134 | 3 | 88 | 33 |
| Reviewed headline | 187 | 122 | 8 | 85 | 31 |
| Original broader | 274 | 155 | 5 | 110 | 48 |
| Reviewed broader | 287 | 145 | 15 | 111 | 57 |

The [matching rules](Resolution.md#which-associations-count) now check the whole normalized title and the evidence for each association. Six original headline spans moved to the broader set alone. Review excluded eleven original headline and five broader-only associations, including [a TV recommendation](https://news.ycombinator.com/item?id=50885146) and [a host mismatch](https://news.ycombinator.com/item?id=50877602). Of 43 added spans, 14 qualified for both sets, 15 for the broader set alone and 14 for neither. All original hypotheses remain in the file.

- **Show rankings changed.** [A recovered endorsement](https://news.ycombinator.com/item?id=50876509) raised Acquired to seven posts and four supporters. [A longer reference](https://news.ycombinator.com/item?id=50882011) to Darknet Diaries now qualifies only under the broader rule. That leaves six headline posts and three supporters for the former leader. Darknet Diaries leads the broader set with 14 posts and six supporters.
- **Shared support stays thin.** Each of the 31 headline pairs has one shared supporter. Dropping the longest list leaves 25 pairs. The Rest Is Politics replaces The Ezra Klein Show at the top of the betweenness ranking.
- **Context changes the pair ranking.** A [reply](https://news.ycombinator.com/item?id=50883335) refers to the history show named by its [parent](https://news.ycombinator.com/item?id=50883163). The original headline pair linked Legacy to a cryptocurrency podcast with the same short name. Only the broader rule now links Legacy to Empire: World History. Both supporters came from that one exchange. The other pair with two supporters is Search Engine and Darknet Diaries, from [separate](https://news.ycombinator.com/item?id=50880473) [posts](https://news.ycombinator.com/item?id=50887478). Both pairs survive removal of the two longest lists, which leaves 37 broader pairs.
- **Episodes still tie.** The original three headline episodes came from [one post](https://news.ycombinator.com/item?id=50884198). Each of the eight now appears in just one post. [Numbered links](https://news.ycombinator.com/item?id=50880996) supply three more, and the [Acquired](https://news.ycombinator.com/item?id=50877348) and [Search Engine](https://news.ycombinator.com/item?id=50888985) posts supply one each. The broader set includes 15 episodes from six posts. [Two guest leads](https://news.ycombinator.com/item?id=50888985) lack matching entries in the short archive and [another interview](https://news.ycombinator.com/item?id=50885581) has two plausible matches.
- **Few replies permit comparison.** Of 1,055 headline reply–target pairs, 908 come from replies to the opening post. Fourteen identify the same target and six permit a stance comparison, up from eleven and four. The two additional agreements come from replies about [Acquired](https://news.ycombinator.com/item?id=50877348) and [Cheeky Pint](https://news.ycombinator.com/item?id=50885599). All six agree. This small, selected sample cannot establish consensus.

Review targeted omissions and conflicts identified in a sample. Remaining title collisions, missed references and mixed opinions reduced to one stance can change these results. The notebook reports each set separately and includes digests for the original evidence, review, revised evidence and projection.

### Inspect the records

Verification reconstructs the typed records and recomputes coverage, support, pair evidence and projection. It checks metric coverage and settings without running GDS. The graph can be read directly in Python.

```python
from pathlib import Path
from hn_podcast_graph.pipeline import verify
from hn_podcast_graph.measures import measure

study = verify(Path("hn-podcasts-2026.rl"))
print(study.provenance.counts, study.provenance.cost)
print(study.headline.supporters)
broader = measure(study.capture, study.extractions, study.resolution, analysis_set="broader")
print(study.headline.included_mentions, broader.included_mentions)
```

Use [the graph schema](hn_podcast_graph/contracts.py) and [stage interfaces](STAGES.md) to trace a claim. `Capture.id` is the HN digest. `Post` links to its capture, parent and mentions. Each `CANDIDATE` edge retains the original score and reasoning. A show or episode links to publisher observations through `EVIDENCED_BY`. Headline shows carry `supporters`, `component`, `community` and `betweenness`. Each `CO_RECOMMENDED` edge records distinct shared supporters, Jaccard overlap and the supporting post IDs. The results describe one conversation.
