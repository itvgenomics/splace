"""Species delimitation by published programs, as in the desktop app:

- on a tree: PTP and mPTP (Zhang et al. 2013; Kapli et al. 2017) with the
  mPTP program, by maximum likelihood; GMYC (Pons et al. 2006) in pGMYC
  (Zhang et al. 2013) on the tree made ultrametric by LSD2 (To et al. 2016,
  relative dates);
- on an alignment: ASAP (Puillandre et al. 2021) and ABGD (Puillandre et
  al. 2012), from pairwise distances, read from their SPART files.

    >>> from splace.delimitation import mptp, gmyc, asap, abgd
    >>> d = mptp("ml.treefile", outgroup=["MZ102", "MZ103"], alignment="COI.fasta")
    >>> len(d.species), d.lrt_passed
    >>> asap("COI.fasta", distance="k2p").partitions[0]

Each result has ``species`` (a list of lists of tip names), and
:func:`delimitation_table` writes one row per tip.
"""
from __future__ import annotations

import json
import logging
import math
import os
import re
import sys
from dataclasses import dataclass, field

from .sequences import SequencesLike, read_sequences, write_fasta
from .steps import Step
from .tools import run_tool, tool_version
from .trees import Node, read_tree, rooted_binary, to_newick, parse_newick

log = logging.getLogger("splace")

DISTANCES = {"k2p": 0, "jc69": 1, "tn93": 2, "p": 3}
DISTANCE_LABELS = {"k2p": "Kimura 2-parameter (K2P)", "jc69": "Jukes-Cantor (JC69)", "tn93": "Tamura-Nei (TN93)", "p": "p-distance"}


@dataclass
class Delimitation:
    method: str
    species: list[list[str]]
    source: str = ""
    lrt_passed: bool | None = None
    pvalue: float | None = None
    log_likelihood: float | None = None
    null_log_likelihood: float | None = None
    minbr: float | None = None
    partitions: list[list[list[str]]] = field(default_factory=list)
    partition_notes: list[str] = field(default_factory=list)
    chosen: int = 0
    files: dict[str, str] = field(default_factory=dict)
    step: Step | None = None

    @property
    def singletons(self) -> int:
        return sum(len(s) == 1 for s in self.species)

    def species_of(self) -> dict[str, int]:
        return {tip: i + 1 for i, s in enumerate(self.species) for tip in s}


def delimitation_table(results: list[Delimitation], path: str) -> str:
    """One row per tip, one column per delimitation (its species number)."""
    tips = sorted({t for d in results for s in d.species for t in s})
    cols = [f"{d.method}" + (f" ({d.source})" if d.source else "") for d in results]
    with open(path, "w", encoding="utf-8") as handle:
        handle.write("tip\t" + "\t".join(cols) + "\n")
        maps = [d.species_of() for d in results]
        for t in tips:
            handle.write(t + "\t" + "\t".join(str(m.get(t, "")) for m in maps) + "\n")
    return path


def _mptp_tree(tree, outgroup) -> tuple[str, list[str]]:
    """The tree as mPTP reads it (binary, no labels, every branch with a
    length); the outgroups found in it."""
    t = read_tree(tree)
    names = set(t.tip_names())
    og = [o for o in outgroup if o in names]
    t = rooted_binary(t, og)
    for n in t.nodes():
        if n.parent is not None and (n.length is None or n.length < 0 or math.isnan(n.length)):
            n.length = 0.0
    return to_newick(t, labels=False), og


def parse_mptp(text: str) -> tuple[list[list[str]], dict]:
    species, current = [], None
    for raw in text.splitlines():
        line = raw.strip()
        if re.fullmatch(r"Species\s+\d+:", line):
            current = []
            species.append(current)
        elif current is not None and line:
            current.append(line)
        elif not line:
            current = None

    def value(key: str) -> float | None:
        m = re.search(re.escape(key) + r"[^:]*:\s*(-?[0-9.eE+-]+|nan|-?inf)", text, re.I)
        try:
            return float(m.group(1)) if m else None
        except ValueError:
            return None

    lrt = re.search(r"^LRT:\s*(\w+)", text, re.M)
    return [s for s in species if s], {"null": value("Null-model score"), "best": value("Best score for"), "p": value("LRT computed p-value"),
                                       "lrt": None if not lrt else lrt.group(1).lower() == "passed"}


def mptp(tree, *, model: str = "multi", outgroup=(), crop_outgroup: bool = True, alignment: SequencesLike | None = None,
         minbr: float | None = None, pvalue: float = 0.001, output_dir: str = ".") -> Delimitation:
    """PTP (``model="single"``) or mPTP (``model="multi"``) on an ML tree.

    Parameters
    ----------
    tree:
        The ML tree (Newick file or string; branch lengths in substitutions
        per site).
    outgroup, crop_outgroup:
        Tips that root the tree; with ``crop_outgroup`` they are left out of
        the delimitation (``--outgroup_crop``).
    alignment:
        The alignment of the tree: mPTP then detects the minimum branch
        length from its p-distances (``--minbr_auto``); else ``minbr``.
    pvalue:
        Significance of the likelihood-ratio test against one species.
    """
    output_dir = os.path.abspath(output_dir)
    os.makedirs(output_dir, exist_ok=True)
    newick, og = _mptp_tree(tree, outgroup)
    tree_path = os.path.join(output_dir, "tree_for_mptp.nwk")
    with open(tree_path, "w", encoding="utf-8") as handle:
        handle.write(newick + "\n")
    tips = len(parse_newick(newick).tips())
    crop = crop_outgroup and og and len(og) < tips - 2
    if alignment is not None and minbr is None:
        fasta = write_fasta(read_sequences(alignment), os.path.join(output_dir, "alignment_for_minbr.fasta"))
        prefix = os.path.join(output_dir, "minbr")
        run_tool("mptp", ["--minbr_auto", fasta, "--tree_file", tree_path, "--output_file", prefix] + (["--outgroup", ",".join(og)] if og else []), output_dir)
        if os.path.exists(prefix + ".txt"):
            m = re.search(r"should be set to\s+([0-9.eE+-]+)", open(prefix + ".txt", encoding="utf-8").read())
            minbr = float(m.group(1)) if m else None
    label = "PTP" if model == "single" else "mPTP"
    prefix = os.path.join(output_dir, label.lower())
    args = ["--ml", f"--{model}", "--tree_file", tree_path, "--output_file", prefix]
    if og:
        args += ["--outgroup", ",".join(og)] + (["--outgroup_crop"] if crop else [])
    if minbr is not None:
        args += ["--minbr", f"{minbr:.6g}"]
    args += ["--pvalue", f"{pvalue:g}"]
    run_tool("mptp", args, output_dir)
    species, v = parse_mptp(open(prefix + ".txt", encoding="utf-8").read())
    d = Delimitation(label, species, lrt_passed=v["lrt"], pvalue=v["p"], log_likelihood=v["best"], null_log_likelihood=v["null"], minbr=minbr,
                     files={"txt": prefix + ".txt", "svg": prefix + ".svg"})
    d.step = Step(label.lower(), "mPTP", tool_version("mptp"), params={"model": model, "outgroup": og, "crop_outgroup": bool(crop),
                                                                      "minbr": minbr, "minbr_auto": alignment is not None, "pvalue": pvalue},
                  facts={"species": len(species), "singletons": d.singletons, "lrt_passed": d.lrt_passed})
    log.info("%s: %d species%s", label, len(species), "" if d.lrt_passed is not False else " (LRT not passed: one species)")
    return d


def gmyc(tree, *, outgroup=(), seq_length: int = 1000, pvalue: float = 0.01, output_dir: str = ".") -> Delimitation:
    """Single-threshold GMYC on the ML ``tree`` made ultrametric by LSD2
    (relative dates: root 0, tips 1), rooted on ``outgroup`` and without it
    (or with the root estimated by LSD2). ``seq_length``: sites of the
    alignment of the tree."""
    output_dir = os.path.abspath(output_dir)
    os.makedirs(output_dir, exist_ok=True)
    t = read_tree(tree)
    names = set(t.tip_names())
    og = [o for o in outgroup if o in names]
    for n in t.nodes():
        n.label = None
    tree_path = os.path.join(output_dir, "ml_tree.nwk")
    with open(tree_path, "w", encoding="utf-8") as handle:
        handle.write(to_newick(t, labels=False) + "\n")
    use_og = og and len(og) < len(names) - 2
    args = ["-i", tree_path, "-s", str(seq_length), "-a", "0", "-z", "1", "-o", os.path.join(output_dir, "lsd2")]
    if use_og:
        og_file = os.path.join(output_dir, "outgroup.txt")
        with open(og_file, "w", encoding="utf-8") as handle:
            handle.write(f"{len(og)}\n" + "\n".join(og) + "\n")
        args[4:4] = ["-g", og_file, "-G"]
    else:
        args[4:4] = ["-r", "a"]
    run_tool("lsd2", args, output_dir)
    nexus = open(os.path.join(output_dir, "lsd2.date.nexus"), encoding="utf-8").read()
    m = re.search(r"tree\s+[^=]*=\s*(.*?;)", nexus, re.I | re.S)
    if not m:
        raise RuntimeError("LSD2 wrote no dated tree.")
    um = parse_newick(re.sub(r"\s+", "", re.sub(r"\[[^\]]*\]", "", m.group(1))))
    for n in um.nodes():
        if not n.is_tip:
            n.label, n.name = None, ""
    um_path = os.path.join(output_dir, "ultrametric_tree.nwk")
    with open(um_path, "w", encoding="utf-8") as handle:
        handle.write(to_newick(um) + "\n")
    from ._gmyc import splace_gmyc
    result = splace_gmyc.run(open(um_path, encoding="utf-8").read().strip(), pvalue)
    with open(os.path.join(output_dir, "gmyc.json"), "w", encoding="utf-8") as handle:
        json.dump(result, handle, indent=1)
    d = Delimitation("GMYC", result["species"], lrt_passed=result["lrt_passed"], pvalue=result["pvalue"], log_likelihood=result["best_logl"],
                     null_log_likelihood=result["null_logl"], files={"json": os.path.join(output_dir, "gmyc.json"), "ultrametric": um_path})
    d.step = Step("gmyc", "GMYC (pGMYC)", "1.1", params={"pvalue": pvalue, "outgroup": og, "rooted_on_outgroup": bool(use_og),
                                                           "lsd2": tool_version("lsd2"), "seq_length": seq_length},
                  facts={"species": len(d.species), "threshold_species": result.get("threshold_species"), "lrt_passed": d.lrt_passed})
    log.info("GMYC: %d species", len(d.species))
    return d


def _delim_fasta(sequences: SequencesLike, path: str) -> dict[str, str]:
    """Short ids (``s0001``…), upper case, ``?`` as ``N``: the form ASAP and
    ABGD read without cutting long names. Returns id → name."""
    seqs = read_sequences(sequences)
    names, out = {}, {}
    for i, (n, s) in enumerate(seqs.items(), 1):
        k = f"s{i:04d}"
        names[k] = n
        out[k] = re.sub(r"[?.]", "N", s.upper())
    write_fasta(out, path)
    return names


def parse_spart(text: str, names: dict[str, str] | None = None) -> list[tuple[str, list[list[str]], str | None]]:
    """Partitions of a SPART file (ASAP, ABGD): (name, species, score)."""
    names = names or {}
    lines = re.split(r"\r?\n", text)
    m = re.search(r"N_spartitions\s*=\s*\d+\s*:\s*([^;]*);", text)
    spart_names = [x.strip() for x in m.group(1).split("/")] if m else []
    scores: list[str] = []
    for i, l in enumerate(lines[:-1]):
        if re.search(r"Asap scores|Barcode gap distance", l, re.I):
            scores = [x.strip() for x in re.sub(r"[\[\]]", "", lines[i + 1]).split("/")]
            break
    assigned = []
    start = next((i for i, l in enumerate(lines) if l.strip().startswith("Individual_assignment")), -1)
    if start >= 0:
        for raw in lines[start + 1:]:
            line = raw.strip()
            if not line or line.startswith("["):
                continue
            if line.lower().startswith("end"):
                break
            mm = re.match(r"^(\S+)\s*:\s*([0-9/\s]+);?$", line)
            if mm:
                assigned.append((names.get(mm.group(1), mm.group(1)), [int(v.strip() or 0) for v in mm.group(2).split("/")]))
            if line.endswith(";"):
                break
    count = max((len(a[1]) for a in assigned), default=0)
    out = []
    for k in range(count):
        groups: dict[int, list[str]] = {}
        for name, ids in assigned:
            if k < len(ids):
                groups.setdefault(ids[k], []).append(name)
        out.append((spart_names[k] if k < len(spart_names) else str(k + 1), [groups[g] for g in sorted(groups)], scores[k] if k < len(scores) else None))
    return out


def asap(alignment: SequencesLike, *, distance: str = "k2p", output_dir: str = ".") -> Delimitation:
    """ASAP on an alignment; ``distance``: ``k2p``, ``jc69``, ``tn93`` or
    ``p``. The partitions are ranked by the ASAP score; the first (best)
    is the result, the others are in ``partitions``."""
    output_dir = os.path.abspath(output_dir)
    os.makedirs(output_dir, exist_ok=True)
    names = _delim_fasta(alignment, os.path.join(output_dir, "input.fasta"))
    run_tool("asap", ["-d", str(DISTANCES[distance]), "-o", "asap", "input.fasta"], output_dir)
    sparts = sorted(f for f in os.listdir(os.path.join(output_dir, "asap")) if f.endswith(".spart"))
    if not sparts:
        raise RuntimeError("ASAP wrote no SPART file.")
    parts = parse_spart(open(os.path.join(output_dir, "asap", sparts[0]), encoding="utf-8").read(), names)
    d = Delimitation("ASAP", parts[0][1], partitions=[p[1] for p in parts], partition_notes=[f"score {p[2]}" for p in parts],
                     files={"spart": os.path.join(output_dir, "asap", sparts[0])})
    d.step = Step("asap", "ASAP", None, params={"distance": distance}, facts={"species": len(d.species), "partitions": len(parts)})
    log.info("ASAP: %d species (best score)", len(d.species))
    return d


def abgd_priors(p_min: float, p_max: float, steps: int) -> list[float]:
    """The priors ABGD tries: ``steps`` values from ``p_min`` to ``p_max`` (log scale)."""
    if steps <= 1:
        return [p_min]
    scale = math.log10(p_max / p_min) / (steps - 1)
    init = math.log10(p_min)
    return [p_min if i == 0 else 10 ** (init + scale * i) for i in range(steps - 1)] + [p_max]


def abgd(alignment: SequencesLike, *, distance: str = "k2p", p_min: float = 0.001, p_max: float = 0.1, steps: int = 10, slope: float = 1.5,
         prior: float = 0.01, output_dir: str = ".") -> Delimitation:
    """ABGD on an alignment: priors of intraspecific divergence from
    ``p_min`` to ``p_max`` in ``steps`` (log scale), relative gap width
    ``slope`` (``-X``; ABGD advises 1.0 when a barcode gap is expected and
    1.5 finds one group). The result is the initial partition at the prior
    nearest ``prior``; every partition is in ``partitions``."""
    if distance not in ("k2p", "jc69"):
        raise ValueError("ABGD offers the k2p and jc69 distances.")
    output_dir = os.path.abspath(output_dir)
    os.makedirs(output_dir, exist_ok=True)
    names = _delim_fasta(alignment, os.path.join(output_dir, "input.fasta"))
    out = run_tool("abgd", ["-a", "-d", str(DISTANCES[distance]), "-p", f"{p_min:g}", "-P", f"{p_max:g}", "-n", str(steps), "-X", f"{slope:g}",
                            "-o", "abgd", "input.fasta"], output_dir)
    folder = os.path.join(output_dir, "abgd")
    sparts = sorted(f for f in os.listdir(folder) if f.endswith(".spart")) if os.path.isdir(folder) else []
    priors = abgd_priors(p_min, p_max, steps)
    partitions, notes, files = [], [], {}
    for f in sparts:
        rec = f.endswith(".rec.spart")
        for i, (_, species, _) in enumerate(parse_spart(open(os.path.join(folder, f), encoding="utf-8").read(), names)):
            partitions.append(species)
            notes.append(f"{'recursive' if rec else 'initial'}|{priors[i] if i < len(priors) else ''}")
        files["spart_rec" if rec else "spart"] = os.path.join(folder, f)
    if not partitions and "Only one partition" in out.stdout:
        partitions, notes = [[list(names.values())]], ["initial|"]
        log.warning("ABGD found one group at every prior with X = %g; ABGD advises a lower X (e.g. 1.0) when a barcode gap is expected.", slope)
    if not partitions:
        raise RuntimeError("ABGD wrote no partition.")
    best, gap = 0, float("inf")
    for i, n in enumerate(notes):
        kind, p = n.split("|")
        if kind == "initial" and p:
            g = abs(math.log(float(p)) - math.log(prior))
            if g < gap:
                best, gap = i, g
    d = Delimitation("ABGD", partitions[best], partitions=partitions, partition_notes=notes, chosen=best, files=files)
    chosen_prior = notes[best].split("|")[1]
    d.step = Step("abgd", "ABGD", None, params={"distance": distance, "p_min": p_min, "p_max": p_max, "steps": steps, "slope": slope},
                  facts={"species": len(d.species), "prior": float(chosen_prior) if chosen_prior else None, "partitions": len(partitions)})
    log.info("ABGD: %d groups (prior %s, initial partition)", len(d.species), chosen_prior)
    return d
