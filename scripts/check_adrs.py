#!/usr/bin/env python3
"""Check the decision log using the graph a contributor actually queries."""
from datetime import date
import json
from pathlib import Path
import re
import subprocess
import sys

DOCS = Path(__file__).resolve().parents[1] / "Docs"
AREAS = {"catalog", "discovery", "engineering", "interface", "library", "offline", "playback"}
SECTIONS = ["Context", "Decision", "Alternatives considered", "Consequences"]
SLUG = r"[a-z0-9]+(?:-[a-z0-9]+)*"
LINK = re.compile(r"\[ADR-(\d{4})\]\(\./([\w-]+)\.md\)")


def query(statement):
    # Read all rows, even under the CLI's default 100-row agent limit.
    result = subprocess.run(
        ["relate", "--load", str(DOCS), "--mode", "jsonl", "--max-rows", "0", statement],
        stdout=subprocess.PIPE, text=True, check=True,
    )
    return [json.loads(line) for line in result.stdout.splitlines() if line.strip()]


def require(condition, message):
    if not condition:
        raise ValueError(message)


def check():
    files = {p.stem: p for p in (DOCS / "adr").glob("*.md") if p.name != "index.md"}
    require(files and (DOCS / "ontology.yaml").is_file(), "Missing ADRs or Docs/ontology.yaml")
    numbers = {}
    for name in sorted(files):
        require(re.fullmatch(r"\d{4}-" + SLUG, name), f"{name}: expected NNNN-short-slug.md")
        require(files[name].read_text(encoding="utf-8").startswith("---\ntype: adr\n"),
                f"{name}: start with type: adr in YAML frontmatter")
        previous = numbers.get(name[:4])
        require(not previous, f"{name}: number already used by {previous}")
        numbers[name[:4]] = name

    indexes = {i["name"] for i in query("SHOW INDEXES") if i["state"] == "ONLINE"}
    for prop in ("area", "date", "status", "title", "body"):
        require(f"adr_{prop}" in indexes, f"Missing online index adr_{prop}")

    rows = query("""MATCH (a:adr)
        RETURN a.name AS name, a.area AS area, a.date AS date, a.status AS status,
               a.tags AS tags, a.title AS title, a.body AS body, a.status_note AS note""")
    records = {row["name"]: row for row in rows}
    # Relate can materialize an unresolved wikilink as a node without a file.
    require(files.keys() == records.keys() and len(rows) == len(files),
            f"ADR files and graph disagree. Check types and wikilinks: {files.keys() ^ records.keys()}")

    edges = query("""MATCH (a:adr)-[r]->(b)
        RETURN a.name AS src, type(r) AS kind, b.name AS dst, labels(b) AS labels""")
    references = {name: set() for name in files}
    replacements = {name: set() for name in files}
    for edge in edges:
        src, kind, dst = edge["src"], edge["kind"], edge["dst"]
        require(src != dst and dst in files and "adr" in edge["labels"], f"{src}: invalid target {dst}")
        require(kind in ("REFERENCES", "SUPERSEDES"), f"{src}: unknown edge {kind}")
        targets = references[src] if kind == "REFERENCES" else replacements[src]
        require(dst not in targets, f"{src}: repeated {kind} link to {dst}")
        targets.add(dst)

    replaced = set()
    for name, row in records.items():
        require(row["area"] in AREAS, f"{name}: unknown area")
        require(row["status"] in ("proposed", "accepted", "superseded"), f"{name}: unknown status")
        try:
            parsed = date.fromisoformat(row["date"])
        except (TypeError, ValueError):
            raise ValueError(f"{name}: expected date YYYY-MM-DD") from None
        require(parsed.isoformat() == row["date"], f"{name}: expected date YYYY-MM-DD")
        tags = row["tags"]
        require(isinstance(tags, list) and tags and
                all(isinstance(t, str) and re.fullmatch(SLUG, t) for t in tags)
                and tags == sorted(set(tags)), f"{name}: use sorted unique kebab-case tags")
        body = row["body"] or ""
        require(row["title"] and body.startswith(f"# {name[:4]}: {row['title']}\n"),
                f"{name}: heading must match number and title")
        sections = re.findall(r"^## (.+)$", body, re.MULTILINE)
        require(sections in (SECTIONS, SECTIONS + ["Later references"]), f"{name}: check section order")
        text = body + "\n" + (row["note"] or "")
        require(not re.search(r"ADR-\d+", LINK.sub("", text)), f"{name}: use relative ADR links")
        citations = set()
        for number, key in LINK.findall(text):
            require(numbers.get(number) == key, f"{name}: incorrect citation ADR-{number} to {key}")
            citations.add(key)
        require(citations == references[name], f"{name}: check REFERENCES for {citations ^ references[name]}")
        for old in replacements[name]:
            require(old < name and old in citations and row["status"] != "proposed",
                    f"{name}: cite an earlier decision and accept before replacing {old}")
            later = (records[old]["body"] or "").partition("\n## Later references\n")[2]
            require((name[:4], name) in LINK.findall(later), f"{old}: link forward to {name} in Later references")
            replaced.add(old)

    historical = {name for name, row in records.items() if row["status"] == "superseded"}
    require(historical == replaced, f"Check superseded status and SUPERSEDES edges: {historical ^ replaced}")
    links = "link" if len(edges) == 1 else "links"
    print(f"ADR checks passed ({len(files)} records, {len(edges)} graph {links}, 5 indexes).")


if __name__ == "__main__":
    try:
        check()
    except FileNotFoundError:
        sys.exit("Install the Relate CLI and make it available on PATH.")
    except (ValueError, subprocess.CalledProcessError) as error:
        sys.exit(f"ADR check failed: {error}")
