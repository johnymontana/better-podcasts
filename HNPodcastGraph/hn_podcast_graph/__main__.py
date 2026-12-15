"""Run from HNPodcastGraph with python -m hn_podcast_graph."""

import argparse
import asyncio
import json
import os
from pathlib import Path

from pydantic import TypeAdapter, ValidationError

from .contracts import Budget, Correction, Revision
from .pipeline import compare, run, verify


def main(argv=None):
    parser = argparse.ArgumentParser(prog="python -m hn_podcast_graph", description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    for name in ("run", "resume"):
        paid = commands.add_parser(name, help=f"{name} a live revision with an explicit USD cap")
        paid.add_argument("directory", type=Path)
        paid.add_argument("--model", required=True)
        for field in Budget.model_fields:
            paid.add_argument("--" + field.replace("_", "-"), required=True)
    replay = commands.add_parser("replay", help="rebuild from frozen inputs with local GDS")
    replay.add_argument("directory", type=Path)
    replay.add_argument("--corrections", type=Path)
    check = commands.add_parser("verify", help="check a single file read-only")
    check.add_argument("file", type=Path)
    paired = commands.add_parser("compare", help="verify and compare two closed files")
    paired.add_argument("first", type=Path)
    paired.add_argument("second", type=Path)
    args = parser.parse_args(argv)

    if args.command == "compare":
        compare(args.first, args.second)
        print("Equivalent graph records and metrics")
        return
    if args.command == "verify":
        study = verify(args.file)
        print(json.dumps({"verified": study.provenance.model_dump(mode="json"),
                          "evidence_digest": study.evidence_digest,
                          "projection_digest": study.gds.projection_digest}, indent=2))
        return

    if args.command == "replay":
        changes = None
        if args.corrections:
            changes = TypeAdapter(Revision | list[Correction]).validate_json(args.corrections.read_bytes())
        output = asyncio.run(run(args.directory, mode=args.command, corrections=changes))
    else:
        if not os.environ.get("OPENAI_API_KEY"):
            parser.error("Set OPENAI_API_KEY for live extraction")
        prices = {k: getattr(args, k) for k in Budget.model_fields}
        budget = Budget.model_validate_json(json.dumps(prices))
        output = asyncio.run(run(args.directory, mode=args.command, model=args.model, budget=budget))
    print(output)


if __name__ == "__main__":
    try:
        main()
    except ValidationError as error:
        raise SystemExit(error.errors(include_input=False, include_url=False)) from None
    except (OSError, RuntimeError, ValueError) as error:
        raise SystemExit(str(error)) from None
