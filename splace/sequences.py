"""Sequences given to SPLACE's functions, in any of the usual forms.

Every analysis function takes its data as a parameter, in whichever form the
caller has it:

- a path to a FASTA file (``"coi.fasta"``);
- a mapping ``{name: sequence}``;
- a list of ``(name, sequence)`` pairs;
- a list of Biopython ``SeqRecord`` objects.

:func:`read_sequences` turns any of them into an ordered ``dict``.
"""
from __future__ import annotations

import os
import re
from typing import Iterable, Mapping, Union

SequencesLike = Union[str, os.PathLike, Mapping[str, str], Iterable]


def read_fasta(path: str | os.PathLike) -> dict[str, str]:
    """``{name: sequence}`` of a FASTA file: the name is the first word of the
    header; the sequence has no spaces or line breaks."""
    out: dict[str, str] = {}
    name, parts = None, []
    with open(path, encoding="utf-8", errors="replace") as handle:
        for line in handle:
            line = line.rstrip("\r\n")
            if line.startswith(">"):
                if name is not None:
                    out[name] = "".join(parts)
                name = line[1:].strip().split()[0] if line[1:].strip() else f"seq{len(out) + 1}"
                parts = []
            elif name is not None:
                parts.append(re.sub(r"\s+", "", line))
    if name is not None:
        out[name] = "".join(parts)
    return out


def read_sequences(data: SequencesLike) -> dict[str, str]:
    """Sequences in any accepted form (see the module docs) as ``{name: sequence}``."""
    if isinstance(data, (str, os.PathLike)):
        if not os.path.isfile(data):
            raise FileNotFoundError(f"FASTA file not found: {data}")
        return read_fasta(data)
    if isinstance(data, Mapping):
        return {str(k): str(v) for k, v in data.items()}
    out: dict[str, str] = {}
    for item in data:
        if hasattr(item, "seq") and hasattr(item, "id"):  # Bio.SeqRecord
            out[str(item.id)] = str(item.seq)
        else:
            name, seq = item
            out[str(name)] = str(seq)
    return out


def write_fasta(sequences: Mapping[str, str], path: str | os.PathLike, width: int = 0) -> str:
    """Writes ``{name: sequence}`` as FASTA (one line per sequence, or lines
    of ``width``) and returns the path."""
    with open(path, "w", encoding="utf-8", newline="\n") as handle:
        for name, seq in sequences.items():
            handle.write(f">{name}\n")
            if width:
                for i in range(0, len(seq), width):
                    handle.write(seq[i:i + width] + "\n")
            else:
                handle.write(seq + "\n")
    return str(path)


def write_phylip(sequences: Mapping[str, str], path: str | os.PathLike) -> str:
    """Sequential PHYLIP with the names separated from the sequences by two
    spaces (the format PAML reads)."""
    seqs = list(sequences.items())
    length = len(seqs[0][1]) if seqs else 0
    with open(path, "w", encoding="utf-8", newline="\n") as handle:
        handle.write(f" {len(seqs)} {length}\n")
        for name, seq in seqs:
            handle.write(f"{name}  {seq}\n")
    return str(path)


def safe_name(name: str) -> str:
    """A taxon name every program accepts: letters, digits, ``_``, ``-`` and
    ``.`` (other characters become ``_``)."""
    s = re.sub(r"[^A-Za-z0-9_.\-]", "_", name.strip())
    return re.sub(r"_+", "_", s).strip("_") or "seq"


def is_aligned(sequences: Mapping[str, str]) -> bool:
    lengths = {len(s) for s in sequences.values()}
    return len(lengths) == 1 and len(sequences) > 1


def ungap(seq: str) -> str:
    return re.sub(r"[-.?\s]", "", seq)
