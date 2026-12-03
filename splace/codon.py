"""Codon-aware alignment and trimming of protein-coding genes.

The DNA of each sequence is put in its reading frame (the frame with the
fewest stop codons under the chosen genetic code), translated, aligned as
amino acids by MAFFT (``--amino``) and back-translated by trimAl
(``-backtrans``), so gaps fall between codons and the frame is kept. The
trimming then removes whole codons: trimAl on the protein alignment with
``-backtrans``, or ClipKIT with ``--codon``.

    >>> from splace.codon import codon_align, trim_alignment
    >>> aln = codon_align("coi.fasta", genetic_code=2, output_dir="out")
    >>> trimmed = trim_alignment(aln, method="trimal", output_dir="out")
    >>> trimmed.alignment            # path of the trimmed codon alignment
"""
from __future__ import annotations

import logging
import os
from dataclasses import dataclass, field

from Bio.Seq import Seq

from .sequences import SequencesLike, read_fasta, read_sequences, safe_name, ungap, write_fasta
from .steps import Step
from .tools import run_tool, tool_version

log = logging.getLogger("splace")

#: NCBI genetic codes most used with organelle genes.
GENETIC_CODES = {1: "Standard", 2: "Vertebrate mitochondrial", 4: "Mold, protozoan and coelenterate mitochondrial",
                 5: "Invertebrate mitochondrial", 9: "Echinoderm and flatworm mitochondrial", 11: "Bacterial, archaeal and plant plastid",
                 13: "Ascidian mitochondrial"}


def translate(dna: str, genetic_code: int = 1) -> str:
    """Amino acids of ``dna`` (from its first base): codons with gaps or
    ambiguous bases become ``X``; stops are ``*``."""
    codons = [dna[i:i + 3].upper() for i in range(0, len(dna) - len(dna) % 3, 3)]
    out = []
    for c in codons:
        if set(c) <= set("ACGTU"):
            out.append(str(Seq(c).translate(table=genetic_code)))
        else:
            out.append("X")
    return "".join(out)


@dataclass
class Frame:
    """Reading frame of one sequence: ``offset`` bases skipped at the start,
    on the given strand, and the stops it has."""

    offset: int
    reverse: bool
    internal_stops: int
    terminal_stop: bool


def find_frame(dna: str, genetic_code: int = 1, try_reverse: bool = False) -> Frame:
    """The frame with the fewest internal stop codons (a stop in the last
    codon is allowed: it ends the gene). Ties keep frame 0, then 1, 2, and
    the forward strand."""
    seq = ungap(dna).upper()
    best = None
    strands = [False, True] if try_reverse else [False]
    for rev in strands:
        s = str(Seq(seq).reverse_complement()) if rev else seq
        for off in range(3):
            prot = translate(s[off:], genetic_code)
            terminal = prot.endswith("*")
            stops = prot.rstrip("*").count("*")
            f = Frame(off, rev, stops, terminal)
            if best is None or stops < best.internal_stops:
                best = f
    return best


@dataclass
class CodonAlignment:
    """A codon alignment and how it was made."""

    alignment: str  # codon alignment (FASTA, frame 0)
    protein_alignment: str
    cds: str  # the in-frame sequences that were aligned
    genetic_code: int
    frames: dict[str, Frame] = field(default_factory=dict)
    excluded: dict[str, str] = field(default_factory=dict)
    step: Step | None = None

    @property
    def length(self) -> int:
        seqs = read_fasta(self.alignment)
        return len(next(iter(seqs.values()))) if seqs else 0


def codon_align(
    sequences: SequencesLike,
    *,
    genetic_code: int = 1,
    output_dir: str = ".",
    name: str = "marker",
    threads: int = 1,
    mafft_strategy: str = "--auto",
    try_reverse: bool = False,
    keep_internal_stops: bool = False,
) -> CodonAlignment:
    """Aligns protein-coding sequences by codons.

    Parameters
    ----------
    sequences:
        DNA (unaligned; gaps are removed) as a FASTA path, ``{name: seq}``,
        pairs or SeqRecords.
    genetic_code:
        NCBI translation table (2: vertebrate mitochondrial, 5: invertebrate
        mitochondrial, 11: plastid, 1: standard…), used to find the frame
        and to translate.
    output_dir, name:
        Files are written as ``<output_dir>/<name>_*.fasta``.
    threads, mafft_strategy:
        MAFFT ``--thread`` and strategy (``--auto``, ``--localpair
        --maxiterate 1000``…).
    try_reverse:
        Also try the reverse complement (sequences in mixed orientation).
    keep_internal_stops:
        Keep sequences whose best frame still has stop codons (as ``X``);
        by default they are excluded (pseudogenes, NUMTs or errors).
    """
    output_dir = os.path.abspath(output_dir)
    os.makedirs(output_dir, exist_ok=True)
    seqs = {safe_name(k): ungap(v).upper() for k, v in read_sequences(sequences).items()}
    frames, excluded, cds, prots = {}, {}, {}, {}
    for n, s in seqs.items():
        f = find_frame(s, genetic_code, try_reverse)
        frames[n] = f
        if f.internal_stops and not keep_internal_stops:
            excluded[n] = f"{f.internal_stops} internal stop codon(s) in the best frame (code {genetic_code})"
            continue
        dna = str(Seq(s).reverse_complement()) if f.reverse else s
        dna = dna[f.offset:]
        dna = dna[: len(dna) - len(dna) % 3]
        prot = translate(dna, genetic_code)
        if prot.endswith("*"):
            prot, dna = prot[:-1], dna[:-3]
        if "*" in prot:  # kept by keep_internal_stops: the codon stays, read as X
            prot = prot.replace("*", "X")
        cds[n], prots[n] = dna, prot
    if len(cds) < 2:
        raise ValueError(f"Fewer than 2 sequences in frame under genetic code {genetic_code}: {excluded}")
    base = os.path.join(output_dir, name)
    cds_path = write_fasta(cds, f"{base}_cds.fasta")
    prot_path = write_fasta(prots, f"{base}_protein.fasta")
    out = run_tool("mafft", [*mafft_strategy.split(), "--amino", "--thread", str(threads), "--quiet", prot_path], output_dir)
    prot_aln = f"{base}_protein_aligned.fasta"
    with open(prot_aln, "w", encoding="utf-8", newline="\n") as handle:
        handle.write(out.stdout)
    codon_aln = f"{base}_codon_aligned.fasta"
    # -ignorestopcodon: trimAl checks stops with the standard code (TGA is
    # Trp in mitochondria); the frames were checked here with the right code.
    run_tool("trimal", ["-in", prot_aln, "-backtrans", cds_path, "-ignorestopcodon", "-out", codon_aln], output_dir)
    aligned = read_fasta(codon_aln)
    length = len(next(iter(aligned.values())))
    log.info("%s: %d sequences aligned by codons (%d bp, code %d); %d excluded", name, len(aligned), length, genetic_code, len(excluded))
    reversed_n = sum(f.reverse for f in frames.values())
    step = Step("codon_alignment", "MAFFT", tool_version("mafft"),
                params={"strategy": mafft_strategy, "genetic_code": genetic_code, "back_translation": f"trimAl {tool_version('trimal') or ''} -backtrans".strip(),
                        "try_reverse": try_reverse},
                facts={"marker": name, "sequences": len(aligned), "length": length, "excluded": len(excluded), "reversed": reversed_n})
    return CodonAlignment(codon_aln, prot_aln, cds_path, genetic_code, frames, excluded, step)


@dataclass
class TrimResult:
    alignment: str
    method: str
    length_before: int
    length_after: int
    step: Step | None = None


def trim_alignment(aln: CodonAlignment | str, *, method: str = "trimal", trimal_method: str = "-automated1",
                   clipkit_mode: str = "smart-gap", output_dir: str = ".", name: str | None = None) -> TrimResult:
    """Removes poorly aligned regions keeping whole codons.

    ``method``:
    - ``"trimal"``: trimAl ``trimal_method`` on the protein alignment, back
      to codons with ``-backtrans`` (needs a :class:`CodonAlignment`);
    - ``"clipkit"``: ClipKIT ``clipkit_mode`` with ``--codon`` on the codon
      alignment (a :class:`CodonAlignment` or a FASTA path);
    - ``"trimal-columns"``: trimAl on the DNA, column by column (non-coding
      markers; the frame is not kept).
    """
    output_dir = os.path.abspath(output_dir)
    os.makedirs(output_dir, exist_ok=True)
    src = aln.alignment if isinstance(aln, CodonAlignment) else str(aln)
    name = name or os.path.splitext(os.path.basename(src))[0].replace("_codon_aligned", "")
    before = len(next(iter(read_fasta(src).values())))
    out = os.path.join(output_dir, f"{name}_trimmed.fasta")
    if method == "trimal":
        if not isinstance(aln, CodonAlignment):
            raise ValueError("trimAl by codons needs the CodonAlignment of codon_align (its protein alignment and CDS).")
        run_tool("trimal", ["-in", aln.protein_alignment, *trimal_method.split(), "-backtrans", aln.cds, "-ignorestopcodon", "-out", out], output_dir)
        tool, params = "trimAl", {"method": trimal_method, "codon": "-backtrans -ignorestopcodon"}
    elif method == "clipkit":
        run_tool("clipkit", [src, "-m", clipkit_mode, "--codon", "-o", out], output_dir)
        tool, params = "ClipKIT", {"mode": clipkit_mode, "codon": "--codon"}
    elif method == "trimal-columns":
        run_tool("trimal", ["-in", src, *trimal_method.split(), "-out", out], output_dir)
        tool, params = "trimAl", {"method": trimal_method}
    else:
        raise ValueError(f"Unknown trimming method {method!r} (trimal, clipkit, trimal-columns).")
    after = len(next(iter(read_fasta(out).values())))
    log.info("%s: %d → %d sites (%s)", name, before, after, tool)
    step = Step("trimming", tool, tool_version("trimal" if tool == "trimAl" else "clipkit"), params=params,
                facts={"marker": name, "before": before, "after": after, "removed": before - after})
    return TrimResult(out, method, before, after, step)
