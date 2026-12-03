"""What each analysis did, for the methods text and ``splace_run.json``.

Every analysis function of SPLACE returns a result with a ``step``: the
program, its version, the parameters and the numbers the methods text
needs. :func:`splace.methods.methods_text` writes the paragraphs from a list
of steps, as the desktop app does from its project.
"""
from __future__ import annotations

from dataclasses import asdict, dataclass, field
from typing import Any


@dataclass
class Step:
    """One analysis: ``kind`` names it (``"bold"``, ``"identify"``,
    ``"codon_alignment"``, ``"trimming"``, ``"saturation"``, ``"ml_tree"``,
    ``"mrbayes"``, ``"mptp"``, ``"gmyc"``, ``"asap"``, ``"abgd"``,
    ``"mcmctree"``, ``"r8s"``…)."""

    kind: str
    tool: str = ""
    version: str | None = None
    params: dict[str, Any] = field(default_factory=dict)
    facts: dict[str, Any] = field(default_factory=dict)
    command: str | None = None

    def to_dict(self) -> dict[str, Any]:
        return asdict(self)

    @classmethod
    def from_dict(cls, d: dict[str, Any]) -> "Step":
        return cls(**{k: d.get(k) for k in ("kind", "tool", "version", "params", "facts", "command") if k in d})
