"""Trees: maximum likelihood with IQ-TREE (Wong et al. 2025) and Bayesian
inference with MrBayes 3.2 (Ronquist et al. 2012).

    >>> from splace.phylo import ml_tree, mrbayes
    >>> ml = ml_tree("COI_trimmed.fasta", partitions="codon", outgroup=["MZ102"], output_dir="ml")
    >>> bi = mrbayes("COI_trimmed.fasta", partitions="codon", outgroup=["MZ102"], generations=2_000_000, output_dir="bayes")
    >>> bi.consensus, bi.asdsf, bi.max_psrf, bi.min_ess

``partitions`` may be ``None`` (one model for the alignment), ``"codon"``
(by codon position) or a mapping ``{name: "1-600\\3, 601-900\\3"}``.
"""
from __future__ import annotations

import logging
import math
import os
import re
from dataclasses import dataclass, field
from typing import Mapping

from .sequences import SequencesLike, read_sequences, write_fasta, write_phylip
from .steps import Step
from .tools import run_tool, tool_version

log = logging.getLogger("splace")

Partitions = None | str | Mapping[str, str]


def partition_ranges(partitions: Partitions, length: int) -> dict[str, str]:
    """The partitions as ``{name: ranges}`` (``"codon"`` → pos1/pos2/pos3)."""
    if partitions is None:
        return {}
    if partitions == "codon":
        return {f"pos{p}": f"{p}-{length}\\3" for p in (1, 2, 3)}
    if isinstance(partitions, str):
        raise ValueError("partitions: None, 'codon' or {name: ranges}")
    return dict(partitions)


def write_partitions_nexus(ranges: Mapping[str, str], path: str) -> str:
    with open(path, "w", encoding="utf-8") as handle:
        handle.write("#nexus\nbegin sets;\n")
        for n, r in ranges.items():
            handle.write(f"  charset {n} = {r};\n")
        handle.write("end;\n")
    return path


@dataclass
class TreeResult:
    tree: str  # Newick file (ML tree, or MrBayes' consensus)
    output_dir: str
    consensus: str | None = None
    best_model: str | None = None
    log_likelihood: float | None = None
    files: dict[str, str] = field(default_factory=dict)
    step: Step | None = None


def ml_tree(alignment: SequencesLike, *, output_dir: str = ".", prefix: str = "splace", model: str = "MFP+MERGE",
            partitions: Partitions = None, ufboot: int = 1000, alrt: int = 1000, outgroup=(), threads: str | int = "AUTO",
            seed: int = 12345, extra: str = "") -> TreeResult:
    """Maximum-likelihood tree by IQ-TREE.

    Parameters
    ----------
    model:
        ``MFP`` (ModelFinder), ``MFP+MERGE`` (with partitions merged), or a
        fixed model (``GTR+G``…).
    partitions:
        ``None``, ``"codon"`` or ``{name: ranges}``.
    ufboot, alrt:
        Ultrafast bootstrap (``-B``) and SH-aLRT (``--alrt``) replicates (0: none).
    outgroup:
        Tips that root the tree (``-o``).
    threads, seed, extra:
        ``-T``, ``--seed`` and any other IQ-TREE options.
    """
    output_dir = os.path.abspath(output_dir)
    os.makedirs(output_dir, exist_ok=True)
    seqs = read_sequences(alignment)
    length = len(next(iter(seqs.values())))
    aln = write_fasta(seqs, os.path.join(output_dir, f"{prefix}_alignment.fasta"))
    ranges = partition_ranges(partitions, length)
    if not ranges and "MERGE" in model:
        model = model.replace("+MERGE", "")
    args = ["-s", aln, "-m", model, "-T", str(threads), "--seed", str(seed), "--prefix", prefix, "--redo"]
    if ranges:
        args[2:2] = ["-p", write_partitions_nexus(ranges, os.path.join(output_dir, f"{prefix}_partitions.nex"))]
    if ufboot:
        args += ["-B", str(ufboot)]
    if alrt:
        args += ["--alrt", str(alrt)]
    og = [o for o in outgroup if o in seqs]
    if og:
        # IQ-TREE drops identical sequences before the search and then stops
        # when one of them is an outgroup ("Alignment does not have specified
        # outgroup taxon"): they are kept when the tree is rooted.
        args += ["-o", ",".join(og), "--keep-ident"]
    args += extra.split()
    run_tool("iqtree", args, output_dir)
    base = os.path.join(output_dir, prefix)
    report = open(f"{base}.iqtree", encoding="utf-8").read() if os.path.exists(f"{base}.iqtree") else ""
    best = m.group(1) if (m := re.search(r"Best-fit model according to \w+:\s*(\S+)", report)) else None
    lnl = float(m.group(1)) if (m := re.search(r"Log-likelihood of the tree:\s*(-?[\d.]+)", report)) else None
    files = {k: f"{base}.{ext}" for k, ext in (("tree", "treefile"), ("consensus", "contree"), ("report", "iqtree"), ("log", "log"),
                                                ("scheme", "best_scheme.nex")) if os.path.exists(f"{base}.{ext}")}
    step = Step("ml_tree", "IQ-TREE", tool_version("iqtree"),
                params={"model": model, "partitions": list(ranges) or None, "ufboot": ufboot, "alrt": alrt, "outgroup": og, "seed": seed},
                facts={"taxa": len(seqs), "sites": length, "best_model": best, "log_likelihood": lnl}, command="iqtree3 " + " ".join(args))
    log.info("IQ-TREE: %s%s", f"lnL {lnl}" if lnl else "done", f", {best}" if best else "")
    return TreeResult(files["tree"], output_dir, files.get("consensus"), best, lnl, files, step)


# ------------------------------------------------------------------ MrBayes --

@dataclass(frozen=True)
class MrBayesModel:
    """A model as MrBayes writes it: ``lset nst rates`` and, for models with
    equal base frequencies, ``prset statefreqpr=fixed(equal)``."""

    nst: int = 6
    rates: str = "invgamma"
    equal_freqs: bool = False
    source: str = "GTR+I+G"


def mrbayes_model(model: str) -> MrBayesModel | None:
    """MrBayes form of an IQ-TREE DNA model (``HKY+F+G4``, ``K2P+I``…); ``None``
    when MrBayes has no such model."""
    parts = re.sub(r"\{[^}]*\}", "", model.strip()).split("+")
    base = {"JC": (1, True), "JC69": (1, True), "F81": (1, False), "K2P": (2, True), "K80": (2, True), "HKY": (2, False),
            "HKY85": (2, False), "SYM": (6, True), "GTR": (6, False)}.get(parts[0].upper())
    if base is None:
        return None
    nst, equal = base
    inv = gamma = False
    for p in (x.upper() for x in parts[1:]):
        if p == "I":
            inv = True
        elif re.fullmatch(r"G\d*", p):
            gamma = True
        elif p in ("F", "FO"):
            equal = False
        elif p == "FQ":
            equal = True
        else:
            return None
    rates = "invgamma" if inv and gamma else "gamma" if gamma else "propinv" if inv else "equal"
    return MrBayesModel(nst, rates, equal, model.strip())


def _mb_name(name: str) -> str:
    s = re.sub(r"[^A-Za-z0-9_]", "_", name)
    return f"p_{s}" if re.match(r"\d", s) else s


def _mb_names(names) -> list[str]:
    """Charset names MrBayes accepts: the subset's own name while short
    (MrBayes rejects long ones, such as the merged subsets of ModelFinder),
    ``p<i>`` otherwise; always unique."""
    out: list[str] = []
    for i, n in enumerate(names, 1):
        s = _mb_name(n)
        out.append(s if len(s) <= 30 and s not in out else f"p{i}")
    return out


def mrbayes_nexus(sequences: Mapping[str, str], *, models: Mapping[str, tuple[str, MrBayesModel]] | MrBayesModel, generations: int,
                  runs: int, chains: int, sample_freq: int, burnin: float, seed: int, outgroup=(), stop_rule: bool = False,
                  stop_value: float = 0.01, temperature: float = 0.1, prefix: str = "splace") -> str:
    """The NEXUS MrBayes runs. ``models``: one :class:`MrBayesModel` for the
    whole alignment, or ``{partition: (ranges, model)}``."""
    n, length = len(sequences), len(next(iter(sequences.values())))
    width = max(len(k) for k in sequences) + 2
    lines = ["#NEXUS", "", "begin data;", f"  dimensions ntax={n} nchar={length};", "  format datatype=dna missing=? gap=-;", "  matrix"]
    lines += [f"    {k.ljust(width)}{v}" for k, v in sequences.items()]
    lines += ["  ;", "end;", "", "begin mrbayes;", f"  set autoclose=yes nowarn=yes seed={seed} swapseed={seed};"]
    og = [o for o in outgroup if o in sequences]
    if og:
        lines.append(f"  outgroup {og[0]};")

    def lset(m: MrBayesModel, apply: str) -> list[str]:
        out = [f"  lset applyto=({apply}) nst={m.nst} rates={m.rates};"]
        if m.equal_freqs:
            out.append(f"  prset applyto=({apply}) statefreqpr=fixed(equal);")
        return out

    if isinstance(models, MrBayesModel):
        lines += lset(models, "all")
    elif len(models) == 1:
        lines += lset(next(iter(models.values()))[1], "all")
    else:
        names = _mb_names(list(models))
        for name, full, (ranges, _) in zip(names, models, models.values()):
            if name != _mb_name(full):
                lines.append(f"  [{name}: {full}]")
            lines.append(f"  charset {name} = {ranges.replace(',', ' ')};")
        lines += [f"  partition splace = {len(names)}: {', '.join(names)};", "  set partition=splace;"]
        for i, (_, m) in enumerate(models.values(), 1):
            lines += lset(m, str(i))
        lines += ["  unlink statefreq=(all) revmat=(all) shape=(all) pinvar=(all) tratio=(all);", "  prset applyto=(all) ratepr=variable;"]
    diagn = max(sample_freq, (generations // 100) // sample_freq * sample_freq)
    stop = f" stoprule=yes stopval={stop_value}" if stop_rule else ""
    lines += [f"  mcmcp ngen={generations} nruns={runs} nchains={chains} temp={temperature} samplefreq={sample_freq} printfreq={sample_freq} "
              f"diagnfreq={diagn} burninfrac={burnin} relburnin=yes{stop} checkpoint=yes checkfreq={max(diagn, sample_freq * 10)} filename={prefix};",
              "  mcmc;", "  sump;", "  sumt conformat=simple;", "end;", ""]
    return "\n".join(lines)


def consensus_newick(con_tre: str) -> str | None:
    """The consensus of ``sumt conformat=simple`` (``.con.tre``) as Newick
    with names, posterior probabilities as labels and branch lengths."""
    block = re.search(r"translate\s+([^;]+);", con_tre, re.I)
    table = dict(re.findall(r"(\S+)\s+([^,\s]+)\s*,?", block.group(1))) if block else {}
    m = re.search(r"tree\s+\S+\s*=\s*(?:\[[^\]]*\]\s*)?(\(.*;)", con_tre, re.I)
    if not m:
        return None
    return re.sub(r"([(,])(\d+)(?=[:,)])", lambda x: x.group(1) + table.get(x.group(2), x.group(2)), m.group(1))


@dataclass
class BayesResult(TreeResult):
    asdsf: float | None = None
    max_psrf: float | None = None
    min_ess: float | None = None
    marginal_lnl: float | None = None

    @property
    def converged(self) -> bool:
        """ASDSF < 0.01, PSRF < 1.02 and ESS ≥ 200 (the usual thresholds)."""
        return (self.asdsf is None or self.asdsf < 0.01) and (self.max_psrf is None or self.max_psrf < 1.02) and (self.min_ess is None or self.min_ess >= 200)


def mrbayes(alignment: SequencesLike, *, output_dir: str = ".", prefix: str = "splace", partitions: Partitions = None,
            model: str = "modelfinder", generations: int = 1_000_000, runs: int = 2, chains: int = 4, sample_freq: int = 1000,
            burnin: float = 0.25, seed: int = 12345, outgroup=(), stop_rule: bool = False, stop_value: float = 0.01,
            temperature: float = 0.1, threads: int = 1) -> BayesResult:
    """Bayesian tree by MrBayes.

    Parameters
    ----------
    model:
        ``"modelfinder"``: IQ-TREE's ModelFinder chooses the scheme and the
        model of each partition among those MrBayes has (``--mset mrbayes``,
        partitions merged); or one model for all partitions (``"GTR+I+G"``,
        ``"HKY+G"``…).
    partitions:
        ``None``, ``"codon"`` or ``{name: ranges}``.
    generations, runs, chains, sample_freq, burnin:
        ``ngen``, ``nruns``, ``nchains``, ``samplefreq`` (and printfreq) and
        the fraction discarded (``burninfrac``).
    stop_rule, stop_value:
        Stop once the average standard deviation of split frequencies falls
        below ``stop_value``.
    threads:
        Threads of ModelFinder (MrBayes itself runs on one core).
    """
    output_dir = os.path.abspath(output_dir)
    os.makedirs(output_dir, exist_ok=True)
    seqs = read_sequences(alignment)
    length = len(next(iter(seqs.values())))
    ranges = partition_ranges(partitions, length)
    notes = []
    best = None
    if model == "modelfinder":
        phy = write_phylip(seqs, os.path.join(output_dir, "modelfinder.phy"))
        args = ["-s", phy, "-m", "MF+MERGE" if ranges else "MF", "--mset", "mrbayes", "-T", str(threads), "--prefix", "modelfinder", "--redo"]
        if ranges:
            args[2:2] = ["-p", write_partitions_nexus(ranges, os.path.join(output_dir, "partitions.nex"))]
        run_tool("iqtree", args, output_dir)
        scheme = os.path.join(output_dir, "modelfinder.best_scheme.nex")
        if ranges and os.path.exists(scheme):
            text = open(scheme, encoding="utf-8").read()
            charsets = {m.group(1): ", ".join(m.group(2).split()) for m in re.finditer(r"charset\s+(\S+)\s*=\s*([^;]+);", text, re.I)}
            cp = re.search(r"charpartition\s+\S+\s*=\s*([^;]+);", text, re.I)
            models = {}
            for item in re.sub(r"\{[^}]*\}", "", cp.group(1) if cp else "").split(","):
                if ":" not in item:
                    continue
                mod, name = (x.strip() for x in item.rsplit(":", 1))
                m = mrbayes_model(mod)
                if m is None:
                    notes.append(f"{name}: {mod} → GTR+I+G")
                models[name] = (charsets.get(name, ""), m or MrBayesModel())
        else:
            report = open(os.path.join(output_dir, "modelfinder.iqtree"), encoding="utf-8").read()
            best = m.group(1) if (m := re.search(r"Best-fit model according to \w+:\s*(\S+)", report)) else None
            models = mrbayes_model(best or "") or MrBayesModel()
    else:
        m = mrbayes_model(model)
        if m is None:
            raise ValueError(f"MrBayes has no model {model!r} (JC, F81, K80, HKY, SYM, GTR with +I and +G).")
        models = {k: (r, m) for k, r in ranges.items()} if ranges else m
    nex = mrbayes_nexus(seqs, models=models, generations=generations, runs=runs, chains=chains, sample_freq=sample_freq, burnin=burnin,
                        seed=seed, outgroup=outgroup, stop_rule=stop_rule, stop_value=stop_value, temperature=temperature, prefix=prefix)
    nex_path = os.path.join(output_dir, f"{prefix}.nex")
    with open(nex_path, "w", encoding="utf-8", newline="\n") as handle:
        handle.write(nex)
    asdsf_seen = []

    def watch(line: str) -> None:
        if (m := re.match(r"\s*(\d+) -- [\[(]", line)) and int(m.group(1)) % max(1, generations // 10) == 0:
            log.info("MrBayes: generation %s / %d%s", m.group(1), generations, f" · ASDSF {asdsf_seen[-1]:.4f}" if asdsf_seen else "")
        if m := re.search(r"Average standard deviation of split frequencies:\s*([\d.]+)", line):
            asdsf_seen.append(float(m.group(1)))

    out = run_tool("mrbayes", [os.path.basename(nex_path)], output_dir, on_line=watch)
    with open(os.path.join(output_dir, "mrbayes.log"), "w", encoding="utf-8") as handle:
        handle.write(out.stdout)
    con = os.path.join(output_dir, f"{prefix}.con.tre")
    newick = consensus_newick(open(con, encoding="utf-8").read()) if os.path.exists(con) else None
    if newick is None:
        raise RuntimeError("MrBayes wrote no consensus tree (see mrbayes.log).")
    tree = os.path.join(output_dir, f"{prefix}.consensus.nwk")
    with open(tree, "w", encoding="utf-8") as handle:
        handle.write(newick + "\n")

    def last(pattern: str) -> float | None:
        found = re.findall(pattern, out.stdout)
        return float(found[-1]) if found else None

    min_ess = None
    pstat = os.path.join(output_dir, f"{prefix}.pstat")
    if os.path.exists(pstat):
        rows = [l.split("\t") for l in open(pstat, encoding="utf-8") if l.strip() and not l.startswith("[")]
        if rows and "minESS" in rows[0]:
            col = rows[0].index("minESS")
            vals = [float(r[col]) for r in rows[1:] if len(r) > col and r[col].strip() not in ("", "NA")]
            min_ess = min(vals) if vals else None
    total = re.findall(r"TOTAL\s+(-?[\d.]+)\s+(-?[\d.]+)", out.stdout)
    res = BayesResult(tree, output_dir, tree, best, None, {"nexus": nex_path, "con_tre": con, "pstat": pstat, "log": os.path.join(output_dir, "mrbayes.log")},
                      asdsf=last(r"Average standard deviation of split frequencies\s*=\s*([\d.eE+-]+)") or (asdsf_seen[-1] if asdsf_seen else None),
                      max_psrf=last(r"Maximum PSRF for parameter values\s*=\s*([\d.eE+-]+)"), min_ess=min_ess,
                      marginal_lnl=float(total[-1][1]) if total else None)
    scheme = {k: v[1].source for k, v in models.items()} if isinstance(models, dict) else {"all": models.source}
    res.step = Step("mrbayes", "MrBayes", tool_version("mrbayes"),
                    params={"model": model, "partitions": list(ranges) or None, "generations": generations, "runs": runs, "chains": chains,
                            "sample_freq": sample_freq, "burnin": burnin, "seed": seed, "stop_rule": stop_rule, "stop_value": stop_value,
                            "outgroup": [o for o in outgroup if o in seqs]},
                    facts={"models": scheme, "notes": notes, "asdsf": res.asdsf, "max_psrf": res.max_psrf, "min_ess": res.min_ess,
                           "converged": res.converged, "taxa": len(seqs), "sites": length})
    if not res.converged:
        log.warning("MrBayes did not converge by the usual thresholds (ASDSF %s, max PSRF %s, min ESS %s): run more generations.",
                    res.asdsf, res.max_psrf, res.min_ess)
    return res
