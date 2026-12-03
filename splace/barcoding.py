"""DNA barcoding from a FASTA file, the scenario of the desktop app's third
tutorial: identity of each sequence (BLAST and BOLD), codon alignment,
trimming, saturation test, ML tree, species delimitation (PTP, mPTP, GMYC,
ASAP, ABGD) and, optionally, a Bayesian tree and molecular dating; the
methods text is written at the end.

    >>> from splace.barcoding import barcode
    >>> r = barcode("carangidae_coi.fasta", output_dir="barcoding", genetic_code=2,
    ...             outgroup=["MZ102", "MZ103"], threads=4)
    >>> r.delimitations["mPTP"].species
    >>> print(open(r.files["methods_en"]).read())

Each stage can be switched off (``identify=False``, ``delimit=("mptp",)``…).
"""
from __future__ import annotations

import json
import logging
import os
import time
from dataclasses import dataclass, field

from . import __version__
from .codon import codon_align, trim_alignment
from .dating import Calibration, mcmctree, r8s
from .delimitation import abgd, asap, delimitation_table, gmyc, mptp
from .identify import identification_table, identify as identify_sequences
from .methods import methods_text
from .phylo import ml_tree, mrbayes
from .saturation import saturation_test
from .sequences import SequencesLike, read_sequences, safe_name, write_fasta
from .steps import Step
from .tools import tool_version

log = logging.getLogger("splace")


@dataclass
class BarcodeResult:
    output_dir: str
    alignment: str = ""
    tree: str = ""
    identifications: dict = field(default_factory=dict)
    delimitations: dict = field(default_factory=dict)
    saturation: object = None
    bayes: object = None
    dating: dict = field(default_factory=dict)
    steps: list[Step] = field(default_factory=list)
    files: dict[str, str] = field(default_factory=dict)


def barcode(
    sequences: SequencesLike,
    *,
    output_dir: str = "splace_barcoding",
    marker: str = "COI",
    genetic_code: int = 2,
    identify: bool = True,
    identify_sources=("genbank", "bold"),
    same_species_identity: float = 98.0,
    trim: str = "trimal",
    saturation: bool = True,
    outgroup=(),
    model: str = "MFP+MERGE",
    ufboot: int = 1000,
    alrt: int = 1000,
    delimit=("ptp", "mptp", "gmyc", "asap", "abgd"),
    distance: str = "k2p",
    abgd_slope: float = 1.0,
    bayes: bool = False,
    bayes_generations: int = 1_000_000,
    calibrations=(),
    dating=(),
    root_max: float | None = None,
    threads: int = 4,
    seed: int = 12345,
    languages=("en", "pt", "es"),
) -> BarcodeResult:
    """Runs the barcoding workflow on ``sequences`` (unaligned DNA of one
    protein-coding marker, e.g. COI; a FASTA path, ``{name: seq}``…).

    Parameters
    ----------
    genetic_code:
        NCBI table used to find the reading frame (2: vertebrate
        mitochondrial, 5: invertebrate mitochondrial…).
    identify, identify_sources, same_species_identity:
        Identity of each sequence by BLAST (``genbank``) and the BOLD ID
        engine (``bold``) — needs the internet.
    trim:
        ``trimal`` (by codons, ``-backtrans``), ``clipkit`` (``--codon``) or
        ``none``.
    outgroup:
        Tips that root the trees (left out of PTP/mPTP/GMYC).
    delimit:
        Any of ``ptp``, ``mptp``, ``gmyc``, ``asap``, ``abgd``.
    distance, abgd_slope:
        Distance of ASAP and ABGD (``k2p``, ``jc69``…) and ABGD's relative gap
        width X (1.0 finds the barcode gap of most COI data sets).
    bayes, bayes_generations:
        Also a Bayesian tree by MrBayes (ModelFinder models, by codon position).
    calibrations, dating, root_max:
        :class:`~splace.dating.Calibration` list (or ``name:tipA,tipB:min:max``
        strings) and the programs to date the ML tree with (``mcmctree``,
        ``r8s``).
    languages:
        Methods texts written (``methods_<lang>.md``).
    """
    started = time.time()
    output_dir = os.path.abspath(output_dir)
    os.makedirs(output_dir, exist_ok=True)
    out = BarcodeResult(os.path.abspath(output_dir))
    seqs = {safe_name(k): v for k, v in read_sequences(sequences).items()}
    write_fasta(seqs, os.path.join(output_dir, "00_input.fasta"))
    out.steps.append(Step("input", "", None, facts={"sequences": len(seqs), "marker": marker}))
    og = [safe_name(o) for o in outgroup]

    if identify:
        ids = identify_sequences(seqs, sources=identify_sources, same_species_identity=same_species_identity)
        out.identifications = ids.results
        out.files["identifications"] = identification_table(ids, os.path.join(output_dir, "01_identifications.tsv"))
        out.steps.append(ids.step)

    aln = codon_align(seqs, genetic_code=genetic_code, output_dir=os.path.join(output_dir, "02_alignment"), name=marker, threads=threads)
    out.steps.append(aln.step)
    alignment = aln.alignment
    if trim != "none":
        t = trim_alignment(aln, method=trim, output_dir=os.path.join(output_dir, "02_alignment"), name=marker)
        out.steps.append(t.step)
        alignment = t.alignment
    out.alignment = alignment
    length = len(next(iter(read_sequences(alignment).values())))

    if saturation:
        sat = saturation_test(alignment, output_dir=os.path.join(output_dir, "03_saturation"), marker=marker)
        out.saturation = sat
        out.files["saturation"] = sat.table(os.path.join(output_dir, "03_saturation", "saturation.tsv"))
        out.steps.append(sat.step)

    ml = ml_tree(alignment, output_dir=os.path.join(output_dir, "04_ml_tree"), model=model, partitions="codon", ufboot=ufboot, alrt=alrt,
                 outgroup=og, threads=threads, seed=seed)
    out.tree = ml.tree
    out.steps.append(ml.step)

    folder = os.path.join(output_dir, "05_delimitation")
    for method in delimit:
        sub = os.path.join(folder, method)
        if method in ("ptp", "mptp"):
            d = mptp(ml.tree, model="single" if method == "ptp" else "multi", outgroup=og, alignment=alignment, output_dir=sub)
        elif method == "gmyc":
            d = gmyc(ml.tree, outgroup=og, seq_length=length, output_dir=sub)
        elif method == "asap":
            d = asap(alignment, distance=distance, output_dir=sub)
        elif method == "abgd":
            d = abgd(alignment, distance=distance, slope=abgd_slope, output_dir=sub)
        else:
            raise ValueError(f"Unknown delimitation method {method!r}.")
        out.delimitations[d.method] = d
        out.steps.append(d.step)
    if out.delimitations:
        out.files["delimitations"] = delimitation_table(list(out.delimitations.values()), os.path.join(folder, "delimitations.tsv"))

    if bayes:
        b = mrbayes(alignment, output_dir=os.path.join(output_dir, "06_mrbayes"), partitions="codon", generations=bayes_generations,
                    outgroup=og, seed=seed, threads=threads)
        out.bayes = b
        out.steps.append(b.step)

    cals = [c if isinstance(c, Calibration) else Calibration.parse(c) for c in calibrations]
    for program in dating:
        sub = os.path.join(output_dir, "07_dating", program)
        if program == "mcmctree":
            d = mcmctree(ml.tree, alignment, cals, outgroup=og, output_dir=sub, root_max=root_max, seed=seed)
        elif program == "r8s":
            d = r8s(ml.tree, length, cals, outgroup=og, output_dir=sub, seed=seed)
        else:
            raise ValueError(f"Unknown dating program {program!r} (mcmctree, r8s).")
        out.dating[program] = d
        out.steps.append(d.step)

    for lang in languages:
        path = os.path.join(output_dir, f"methods_{lang}.md")
        with open(path, "w", encoding="utf-8") as handle:
            handle.write(methods_text(out.steps, lang) + "\n")
        out.files[f"methods_{lang}"] = path
    summary = {
        "splace": __version__,
        "workflow": "barcode",
        "finished": time.strftime("%Y-%m-%dT%H:%M:%S%z"),
        "seconds": round(time.time() - started, 1),
        "programs": {s.tool: s.version for s in out.steps if s.tool},
        "steps": [s.to_dict() for s in out.steps],
        "files": {**out.files, "alignment": out.alignment, "ml_tree": out.tree},
        "delimitations": {k: [sorted(s) for s in d.species] for k, d in out.delimitations.items()},
    }
    out.files["summary"] = os.path.join(output_dir, "splace_run.json")
    with open(out.files["summary"], "w", encoding="utf-8") as handle:
        json.dump(summary, handle, indent=2, ensure_ascii=False, default=str)
    log.info("Barcoding finished in %.0f s: %s", time.time() - started, ", ".join(f"{k} {len(v.species)}" for k, v in out.delimitations.items()))
    return out
