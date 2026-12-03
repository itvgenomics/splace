"""Substitution saturation by codon position with PhyKIT (Steenwyk et al.
2021), as in the desktop app.

PhyKIT's ``saturation`` regresses the uncorrected p-distance of every pair
of taxa on their patristic distance in a tree (Philippe et al. 2011): a
slope near 1 means no saturation, the closer to 0 the more saturated. The
tree of all sites is inferred by IQ-TREE (fast search); the branch lengths
of each codon subset (1st, 2nd, 3rd, 1st+2nd positions) are estimated on
that topology (``-te``).

    >>> from splace.saturation import saturation_test
    >>> rep = saturation_test("COI_trimmed.fasta", output_dir="sat")
    >>> rep.slopes            # {'pos1': 0.93, 'pos2': 0.98, 'pos3': 0.23, ...}
    >>> rep.recommendation    # 'keep all positions' / 'exclude the 3rd position'...
"""
from __future__ import annotations

import json
import logging
import os
from dataclasses import dataclass, field

from .sequences import SequencesLike, read_sequences, write_fasta
from .steps import Step
from .tools import run_tool, tool_version

log = logging.getLogger("splace")

SUBSETS = {"pos1": {1}, "pos2": {2}, "pos3": {3}, "pos12": {1, 2}, "all": {1, 2, 3}}
LABELS = {"pos1": "1st", "pos2": "2nd", "pos3": "3rd", "pos12": "1st + 2nd", "all": "all"}


def subset_columns(subset: str, length: int, frame: int = 0) -> list[int]:
    """0-based columns of a codon ``subset`` in an alignment of ``length``
    whose first column is codon position ``frame + 1``."""
    pos = SUBSETS[subset]
    return [c for c in range(length) if ((c - frame) % 3) + 1 in pos]


def verdict(slope: float | None, mean_p: float, sites: int, pairs: int, *, moderate: float = 0.5, saturated: float = 0.3,
            min_sites: int = 30, min_pairs: int = 3, low_divergence: float = 0.03) -> str:
    """``insufficient`` data, ``ok``, ``moderate`` or ``saturated`` (PhyKIT's
    thresholds: slope < 0.5 moderate, < 0.3 substantial saturation; below 3%
    mean p-distance there is too little change to saturate)."""
    if sites < min_sites or pairs < min_pairs or slope is None:
        return "insufficient"
    if mean_p < low_divergence:
        return "ok"
    if slope < saturated:
        return "saturated"
    if slope < moderate:
        return "moderate"
    return "ok"


@dataclass
class SubsetResult:
    subset: str
    sites: int
    pairs: int
    slope: float | None
    mean_p: float
    mean_patristic: float
    verdict: str


@dataclass
class SaturationReport:
    marker: str
    subsets: dict[str, SubsetResult] = field(default_factory=dict)
    recommendation: str = ""
    exclude_positions: list[int] = field(default_factory=list)
    step: Step | None = None

    @property
    def slopes(self) -> dict[str, float | None]:
        return {k: v.slope for k, v in self.subsets.items()}

    def table(self, path: str) -> str:
        with open(path, "w", encoding="utf-8") as handle:
            handle.write("marker\tsubset\tsites\tpairs\tmean_p\tmean_patristic\tphykit_saturation\tverdict\n")
            for s in self.subsets.values():
                handle.write(f"{self.marker}\t{LABELS[s.subset]}\t{s.sites}\t{s.pairs}\t{s.mean_p:.4f}\t{s.mean_patristic:.4f}\t"
                             f"{'NA' if s.slope is None else f'{s.slope:.4f}'}\t{s.verdict}\n")
        return path


def _phykit(args: list[str], cwd: str) -> dict:
    out = run_tool("phykit", ["saturation", *args, "--json"], cwd).stdout
    start = out.find("{")
    if start < 0:
        raise ValueError(f"PhyKIT printed no JSON: {out[:200]}")
    return json.loads(out[start:])


def saturation_test(alignment: SequencesLike, *, output_dir: str = ".", marker: str = "marker", frame: int = 0, coding: bool = True,
                    model: str = "GTR+G", exclude_gaps: bool = False) -> SaturationReport:
    """Tests saturation of an aligned gene (all sites and, when ``coding``,
    each codon position).

    Parameters
    ----------
    alignment:
        The aligned sequences (FASTA path, ``{name: seq}``…), e.g. the
        trimmed codon alignment of :func:`splace.codon.trim_alignment`.
    frame:
        Codon position of the first column minus 1 (0 for codon
        alignments).
    coding:
        False tests only all sites (rRNA, non-coding markers).
    model:
        IQ-TREE model of the gene tree and of the branch lengths of each
        subset.
    exclude_gaps:
        PhyKIT ``-e``: pairs are compared on sites without gaps only.
    """
    output_dir = os.path.abspath(output_dir)
    os.makedirs(output_dir, exist_ok=True)
    seqs = read_sequences(alignment)
    ids = {f"S{i + 1}": n for i, n in enumerate(seqs)}
    rows = list(seqs.values())
    length = len(rows[0])
    with open(os.path.join(output_dir, "taxa.tsv"), "w", encoding="utf-8") as handle:
        handle.writelines(f"{k}\t{v}\n" for k, v in ids.items())

    def write(sub: str) -> str:
        cols = subset_columns(sub, length, frame)
        return write_fasta({k: "".join(r[c] for c in cols) for k, r in zip(ids, rows)}, os.path.join(output_dir, f"{sub}.fasta"))

    all_fasta = write("all")
    run_tool("iqtree", ["-s", all_fasta, "-m", model, "-fast", "-nt", "1", "--prefix", "all", "-redo", "-quiet"], output_dir)
    all_tree = os.path.join(output_dir, "all.treefile")
    rep = SaturationReport(marker)
    for sub in (list(SUBSETS) if coding else ["all"]):
        fasta = all_fasta if sub == "all" else write(sub)
        tree = all_tree
        if sub != "all":
            run_tool("iqtree", ["-s", fasta, "-te", all_tree, "-m", model, "-nt", "1", "--prefix", sub, "-redo", "-quiet"], output_dir)
            tree = os.path.join(output_dir, f"{sub}.treefile")
        flags = ["-a", fasta, "-t", tree] + (["-e"] if exclude_gaps else [])
        summary = _phykit(flags, output_dir)
        verbose = _phykit(flags + ["-v"], output_dir)
        with open(os.path.join(output_dir, f"{sub}_phykit.json"), "w", encoding="utf-8") as handle:
            json.dump({"summary": summary, "pairs": verbose}, handle)
        slope = (summary.get("summary") or {}).get("slope", summary.get("slope"))
        pairs = verbose.get("pairs") or verbose.get("rows") or []
        n = len(pairs)
        mean_p = sum(float(x.get("uncorrected_distance", 0)) for x in pairs) / n if n else 0.0
        mean_d = sum(float(x.get("patristic_distance", 0)) for x in pairs) / n if n else 0.0
        sites = len(subset_columns(sub, length, frame))
        rep.subsets[sub] = SubsetResult(sub, sites, n, None if slope is None else float(slope), mean_p, mean_d,
                                        verdict(None if slope is None else float(slope), mean_p, sites, n))
    # Recommendation, as the app's: the 3rd position saturated while the
    # 1st and 2nd are not → exclude it; all saturated → amino acids.
    v = {k: s.verdict for k, s in rep.subsets.items()}
    if coding and v.get("pos3") == "saturated" and v.get("pos12") in ("ok", "moderate"):
        rep.recommendation = "the 3rd codon position is saturated; it can be excluded or analysed as its own partition"
        rep.exclude_positions = [3]
    elif coding and all(v.get(k) == "saturated" for k in ("pos1", "pos2", "pos3")):
        rep.recommendation = "every codon position is saturated; analyse the gene as amino acids"
    else:
        rep.recommendation = "no position is saturated enough to be excluded; all positions were retained"
    rep.step = Step("saturation", "PhyKIT", tool_version("phykit"),
                    params={"model": model, "iqtree": tool_version("iqtree"), "exclude_gaps": exclude_gaps, "thresholds": {"moderate": 0.5, "saturated": 0.3}},
                    facts={"marker": marker, "slopes": {k: (None if s.slope is None else round(s.slope, 3)) for k, s in rep.subsets.items()},
                           "verdicts": v, "recommendation": rep.recommendation, "coding": coding})
    log.info("%s saturation: %s", marker, ", ".join(f"{LABELS[k]} {s.slope:.3f}" for k, s in rep.subsets.items() if s.slope is not None))
    return rep
