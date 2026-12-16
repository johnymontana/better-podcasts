# Stage interfaces

The modules below live in `hn_podcast_graph/`. Each owns its implementation
and corresponding `tests/test_<module>.py`. The shared [records and graph
schema](hn_podcast_graph/contracts.py) use strict Pydantic validation.
Read persisted records with `model_validate_json` or `TypeAdapter.validate_json`.
The [fixtures](tests/fixtures/) use a synthetic story with ID 1. The live
source starts at item 50876124.

| Module | Entry point | Owns |
| --- | --- | --- |
| `capture.py` | `capture(run_dir: Path, *, replay: bool = False) -> Capture` | Raw HN responses, normalization and capture manifest |
| `extract.py` | `async extract(capture: Capture, run_dir: Path, *, model: str, budget: Budget, replay: bool = False) -> list[Extraction]` | GraphRAG extraction, prompts, usage, spend reservations and responses |
| `resolve.py` | `resolve_live(capture, extractions, run_dir, *, corrections=None) -> Resolution` | Fetch or reuse publisher evidence and bind original choices before sealing |
| `resolve.py` | `resolve_original(capture, extractions, run_dir) -> Resolution` | Reproduce original choices using frozen observations |
| `resolve.py` | `resolve_preview(capture, extractions, run_dir, *, corrections: list[Correction]) -> Resolution` | Try replacement choices for the saved extraction before sealing without writing |
| `resolve.py` | `resolve_reviewed(capture, extractions, run_dir, *, review: Revision, baseline: Resolution) -> Resolution` | Apply review using only observations attested by the verified baseline |
| `resolve.py` | `resolve_frozen(capture: Capture, extractions: list[Extraction], run_dir: Path, *, corrections: list[Correction] \| None = None) -> Resolution` | In-memory preview from cached observations with only the supplied choices |
| `pipeline.py` | `async run(directory: Path, *, mode: str, model: str \| None = None, budget: Budget \| None = None, corrections: list[Correction] \| Revision \| None = None) -> Path` | Run, resume, verified replay and publication |
| `store.py` | `build_graph(capture: Capture, extractions: list[Extraction], resolution: Resolution, provenance: RunProvenance) -> Neo4jGraph`, `RelateWriter(path: Path).write_analysis(headline: Measures, gds_run: GDSRun) -> None` and `add_analysis(graph: Neo4jGraph, headline: Measures, gds_run: GDSRun) -> None` | Checked GraphRAG graph and transactional embedded writer |
| `measures.py` | `measure(capture: Capture, extractions: list[Extraction], resolution: Resolution, *, analysis_set: Literal["headline", "broader"] = "headline") -> Measures` | Discussion and recommendation measures including `Measures.projection: Projection` |
| `gds.py` | `analyze(projection: Projection) -> GDSRun` | Temporary Docker instance, projection, streaming, reconciliation and cleanup |

Additional keyword arguments for injected test dependencies may be local to
each stage. The pipeline owns orchestration, persists the run provenance and
publishes the validated file. Place private runs under `runs/<run_id>/` with
subdirectories `capture/`, `extract/` and `resolve/` for the three network
stages. Each stage receives the run directory and owns its own subdirectory.

A fresh run creates `plan.json` with the directory name as its run ID.
Resume checks the supplied model and budget against the saved plan.
Replay restores them from that plan. Both retain the original run ID and
check normalization, prompt and schema digests, Python and package versions.

| [Command](README.md#capture-and-resume) | Inputs | Publication |
| --- | --- | --- |
| `run` or unsealed `resume` | Live with checkpoints | Seal `manifest.json` and publish in the run directory |
| Sealed `resume` or plain `replay` | Frozen, check against the original manifest | Publish in the run directory |
| `replay --corrections` | Frozen, require the verified original export | Publish in `revisions/<revision_digest>/` |

The CLI still requires a key and explicit model and prices for `resume`.
After sealing, use [replay](README.md#replay-and-compare) without credentials.
Preparation validates the original manifest before opening the capture or
the baseline export. Review digests belong to the reviewed export. The
original manifest retains the exact serialized evidence used for comparison.
The pipeline uses `persistence.save_checkpoint(path, data)` to atomically
write plans, manifests and canonical reviews before starting GDS. It
replaces `hn-podcasts-2026.rl` only after reopening and verifying the staged file.

For live extraction, price a worst-case attempt using the configured USD
rates and bounded input and output token counts. Reserve its cost durably
against the run cap before dispatch, including every retry. Reconcile known
usage, retain uncertain charges across restarts and refuse attempts that
cannot fit. A cache hit requires no new reservation.

During replay, a missing ledger and an empty attempt table both yield
`cache_miss` for available items. Unavailable items keep that status.
Replay never creates a ledger or invokes the model. A corrupt ledger
raises an error.

## Record keys and checks

- `Capture.id` in the graph is the capture digest. Use `capture.post_id(hn_id)`
  and `capture.mention_id(hn_id, mention)`. Text and link offsets refer to the
  same normalized text. Sibling and hypothesis indexes start at zero.
- Use `stable_id("contributor", capture.digest, handle)` for known authors.
  For shows use `stable_id("show", scheme, value)` with a publisher or directory
  ID, then a canonical feed or page URL as fallback. Use
  `stable_id("episode", show_id, scheme, value)` with a GUID or canonical
  episode URL. Keep conflicting IDs separate. Use
  `stable_id("provisional", mention_id, hypothesis_index)` for guesses.
  Key source observations by `stable_id("source", url, retrieved_at.isoformat(), digest or "")`.
- `validate_extractions(capture, extractions)` returns a mention index for
  `resolution.validate_against(index)`. Failures remain visible in partial
  runs and prevent publication. Preserve the original hypothesis order,
  stance and alternatives through any corrections. Each candidate references
  its original index. Only one candidate per mention can count in the broader
  set. Headline eligibility also requires resolution and publisher evidence.
  Keep series references at show level, outside both sets.
- `NODE_PROPERTIES`, `EDGE_PROPERTIES` and `PATTERNS` define the graph.
  Preserve the hypothesis index when writing candidate relationships.
  Set `Candidate.outcome` to one `CandidateOutcome`. JSON records and graph
  edges store its [three derived fields](Resolution.md) unchanged.
  Write one headline pair per sorted show ID pair. Use `projection.digest()`
  for provenance and `gds_run.validate_against(projection)` to check coverage
  including isolates.


## Review provenance

Python callers should replace `resolve(..., replay=...)` with the
[operation for their inputs](Resolution.md#resolver-entry-points).
The top-level `manifest.json` seals the run and closes `resolve_live` and
the bound `resolve_preview`. Use `resolve_original` to check the binding
and replay saved choices. Use `resolve_frozen` for a read-only preview
independent of the binding.

`await pipeline.run(directory, mode="replay", corrections=revision)` verifies the
baseline and passes its resolution into the single matching pass. Read the
[JSON example](README.md#review-missed-mentions-and-corrections) with
`Revision.model_validate_json`. The pipeline converts legacy arrays of
`Correction`, including `[]`, to a `Revision` bound to the verified original.
It stores the normalized review and graph at `revisions/<revision_digest>/`.
The baseline manifest and export stay intact.
Plain replay still requires an exact evidence digest match against that manifest.

- `Capture.baseline_digest` identifies the original logical evidence.
  `Capture.revision_digest` is SHA-256 of compact, sorted-key JSON of the typed
  revision, including the baseline digest, capture digest and normalization.
  Sort corrections by mention ID, additions by item ID, start, end and kind,
  and context IDs numerically. Preserve hypothesis order. The existing
  `correction_digest` still covers just the sorted correction array.
- `Mention.addition_reason` marks a reviewer addition under the same stable
  span ID rules. `Mention.correction_json` records an optional override.
  `CANDIDATE.support_note` explains missing or competing support for an
  addition. Candidate scores and reasons remain separate.
- `verify(path)` reconstructs original extractions and `resolution.additions`
  from the portable file. Pass the originals to `measure` or `build_graph`.
  Both apply `resolution.effective(extractions)` internally before validation.
  Use `validate_extractions(capture, resolution.effective(extractions))` for
  the complete mention index. In `counts_json`, `zero_mentions` counts
  originally empty successes, `mentions` includes additions and `additions`
  gives their count when present.
