"""Atomic publication of study checkpoints."""

from pathlib import Path


def save_checkpoint(path: Path, data: bytes) -> None:
    temp = path.with_suffix(".tmp")
    temp.write_bytes(data)
    temp.replace(path)
