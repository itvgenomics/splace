"""Molecular dating, as in the desktop app:

- MCMCtree of PAML 4.10 (Yang 2007): Bayesian divergence times on the fixed
  rooted topology, calibrations as soft bounds, a strict or relaxed clock
  (independent log-normal or autocorrelated rates; Rannala & Yang 2007),
  with the approximate likelihood (dos Reis & Yang 2011: BASEML first
  computes the gradient and Hessian of the branch lengths) or the exact one;
- r8s 1.81 (Sanderson 2003): penalized likelihood (Sanderson 2002) with the
  smoothing chosen by cross-validation, or a strict clock (Langley & Fitch
  1974), on the branch lengths of the ML tree.

Ages are in millions of years (Ma). A calibrated node is the most recent
common ancestor of two (or more) tips:

    >>> from splace.dating import Calibration, mcmctree, r8s
    >>> cals = [Calibration("root", ["MZ102", "MZ005"], 20, 40)]
    >>> d = mcmctree("ml.treefile", "COI.fasta", cals, outgroup=["MZ102"], output_dir="mcmctree")
    >>> d.root_age, d.root_hpd, d.chronogram
    >>> r = r8s("ml.treefile", 543, [Calibration("root", ["MZ102", "MZ005"], 30, 30)], outgroup=["MZ102"], output_dir="r8s")
"""
from __future__ import annotations

import logging
import math
import os
import re
import shutil
from dataclasses import dataclass, field

from .sequences import SequencesLike, read_sequences, write_phylip
from .steps import Step
from .tools import find_tool, run_tool, tool_version
from .trees import Node, mrca, parse_newick, read_tree, root_to_tip, rooted_binary, tree_height

log = logging.getLogger("splace")


@dataclass
class Calibration:
    """Ages (Ma) of the most recent common ancestor of ``tips``: a minimum
    and/or a maximum; the same value in both fixes the age."""

    name: str
    tips: list[str]
    min_age: float | None = None
    max_age: float | None = None

    @property
    def fixed(self) -> bool:
        return self.min_age is not None and self.min_age == self.max_age

    def check(self) -> None:
        if len(self.tips) < 2:
            raise ValueError(f"Calibration {self.name!r}: give two or more tips.")
        if self.min_age is None and self.max_age is None:
            raise ValueError(f"Calibration {self.name!r}: give a minimum and/or a maximum age.")
        if self.min_age is not None and self.max_age is not None and self.min_age > self.max_age:
            raise ValueError(f"Calibration {self.name!r}: the minimum is older than the maximum.")

    @classmethod
    def parse(cls, text: str) -> "Calibration":
        """``name:tipA,tipB:min:max`` (empty min or max allowed), the form of
        the command line (``--calibration``)."""
        parts = text.split(":")
        if len(parts) != 4:
            raise ValueError(f"Calibration {text!r}: use name:tipA,tipB:min:max")
        name, tips, lo, hi = parts
        return cls(name, [t.strip() for t in tips.split(",") if t.strip()], float(lo) if lo.strip() else None, float(hi) if hi.strip() else None)

    def describe(self) -> str:
        if self.fixed:
            return f"= {self.min_age:g} Ma"
        return ", ".join(x for x in (f"≥ {self.min_age:g}" if self.min_age is not None else "", f"≤ {self.max_age:g}" if self.max_age is not None else "") if x) + " Ma"


def _calibrations(cals) -> list[Calibration]:
    out = [c if isinstance(c, Calibration) else Calibration.parse(c) if isinstance(c, str) else Calibration(**c) for c in cals]
    for c in out:
        c.check()
    return out


def _num(v: float) -> str:
    return f"{v:.6g}"


def mcmctree_bound(c: Calibration, unit: float) -> str:
    """``'B(min,max)'`` soft bounds, ``'L(min)'``, ``'U(max)'`` in MCMCtree's
    time unit; a fixed age becomes narrow bounds (±1%)."""
    if c.fixed:
        return f"'B({_num(c.min_age * 0.99 / unit)},{_num(c.max_age * 1.01 / unit)})'"
    if c.min_age is not None and c.max_age is not None:
        return f"'B({_num(c.min_age / unit)},{_num(c.max_age / unit)})'"
    if c.min_age is not None:
        return f"'L({_num(c.min_age / unit)})'"
    return f"'U({_num(c.max_age / unit)})'"


def mcmctree_tree(rooted: Node, cals: list[Calibration], unit: float = 100, root_max: float | None = None) -> str:
    labels: dict[int, str] = {}
    for c in cals:
        n = mrca(rooted, c.tips)
        if n is None or n.is_tip:
            raise ValueError(f"Calibration {c.name!r}: its tips are not in the tree.")
        labels[id(n)] = mcmctree_bound(c, unit)
    if id(rooted) not in labels:
        if root_max is None:
            raise ValueError("MCMCtree needs a maximum age for the root: calibrate the root or give root_max.")
        labels[id(rooted)] = f"'<{_num(root_max / unit)}'"

    def w(n: Node) -> str:
        return n.name if n.is_tip else "(" + ",".join(w(c) for c in n.children) + ")" + labels.get(id(n), "")

    return f"{len(rooted.tips())} 1\n{w(rooted)};\n"


def mcmctree_ctl(*, usedata: int, rate_mean: float, clock: int, model: int, alpha: float, ncat: int, burnin: int, sample_freq: int,
                 samples: int, seed: int, birth: float = 1, death: float = 1, sampling: float = 0.1) -> str:
    beta = 2 / (rate_mean if rate_mean > 0 else 0.1)
    rows = [("seed", seed), ("seqfile", "alignment.phy"), ("treefile", "tree.tre"), ("mcmcfile", "mcmc.txt"), ("outfile", "out.txt"),
            ("ndata", 1), ("seqtype", 0), ("usedata", "2 in.BV" if usedata == 2 else usedata), ("clock", clock), ("model", model),
            ("alpha", f"{alpha:g}"), ("ncatG", ncat), ("cleandata", 0), ("BDparas", f"{birth:g} {death:g} {sampling:g} C"),
            ("kappa_gamma", "6 2"), ("alpha_gamma", "1 1"), ("rgene_gamma", f"2 {beta:.4g} 1"), ("sigma2_gamma", "1 10 1"),
            ("finetune", "1: .1 .1 .1 .1 .1 .1"), ("print", 1), ("burnin", burnin), ("sampfreq", sample_freq), ("nsample", samples)]
    return "".join(f"{k:>14} = {v}\n" for k, v in rows)


@dataclass
class NodeAge:
    node: str
    mean: float
    low: float
    high: float


@dataclass
class DatingResult:
    method: str
    chronogram: str  # Newick file, branch lengths in Ma
    output_dir: str
    root_age: float | None = None
    root_hpd: tuple[float, float] | None = None
    ages: list[NodeAge] = field(default_factory=list)
    notes: list[str] = field(default_factory=list)
    files: dict[str, str] = field(default_factory=dict)
    step: Step | None = None


CLOCKS = {"strict": 1, "independent": 2, "correlated": 3}
MODELS = {"JC69": 0, "K80": 1, "F81": 2, "F84": 3, "HKY85": 4, "GTR": 7}


def _root_age_guess(rooted: Node, cals: list[Calibration], root_max: float | None) -> float | None:
    for c in cals:
        if mrca(rooted, c.tips) is rooted:
            if c.min_age is not None and c.max_age is not None:
                return (c.min_age + c.max_age) / 2
            return c.max_age or c.min_age
    if root_max is not None:
        return root_max
    ages = [a for c in cals for a in (c.min_age, c.max_age) if a is not None]
    return max(ages) if ages else None


def mcmctree(tree, alignment: SequencesLike, calibrations, *, outgroup=(), output_dir: str = ".", clock: str = "independent",
             model: str = "HKY85", alpha: float = 0.5, ncat: int = 5, approximate: bool = True, burnin: int = 20000, sample_freq: int = 100,
             samples: int = 20000, time_unit: float = 100, root_max: float | None = None, rate_mean: float | None = None, seed: int = 12345,
             birth: float = 1, death: float = 1, sampling: float = 0.1) -> DatingResult:
    """Bayesian dating with MCMCtree.

    Parameters
    ----------
    tree:
        A tree of the taxa (Newick file or string); only its topology is
        used, rooted on ``outgroup`` (or at the midpoint).
    alignment:
        The nucleotide alignment (FASTA path, ``{name: seq}``…).
    calibrations:
        :class:`Calibration` objects (or ``name:tipA,tipB:min:max`` strings).
    clock:
        ``strict``, ``independent`` (log-normal) or ``correlated`` rates.
    model, alpha, ncat:
        BASEML model (JC69, K80, F81, F84, HKY85, GTR) with gamma rates.
    approximate:
        The approximate likelihood (BASEML first); else the exact one.
    burnin, sample_freq, samples:
        MCMC iterations discarded, between samples and samples kept.
    time_unit:
        Ma per MCMCtree time unit (100 keeps the root near 1).
    root_max:
        Maximum age of the root when no calibration bounds it.
    rate_mean:
        Prior mean of the rate (substitutions/site/time unit); by default
        the mean root-to-tip distance of ``tree`` divided by the root age.
    """
    output_dir = os.path.abspath(output_dir)
    os.makedirs(output_dir, exist_ok=True)
    cals = _calibrations(calibrations)
    rooted = rooted_binary(tree, outgroup)
    seqs = read_sequences(alignment)
    tips = set(rooted.tip_names())
    seqs = {k: v for k, v in seqs.items() if k in tips}
    missing = tips - set(seqs)
    if missing:
        raise ValueError(f"Tips without sequences: {', '.join(sorted(missing)[:5])}")
    root_age = _root_age_guess(rooted, cals, root_max)
    if root_age is None:
        raise ValueError("Give at least one calibration or root_max.")
    rate = rate_mean if rate_mean is not None else root_to_tip(rooted) / (root_age / time_unit)
    write_phylip(seqs, os.path.join(output_dir, "alignment.phy"))
    with open(os.path.join(output_dir, "tree.tre"), "w", encoding="utf-8") as handle:
        handle.write(mcmctree_tree(rooted, cals, time_unit, root_max))
    common = dict(rate_mean=rate, clock=CLOCKS[clock], model=MODELS[model], alpha=alpha, ncat=ncat, burnin=burnin, sample_freq=sample_freq,
                  samples=samples, seed=seed, birth=birth, death=death, sampling=sampling)
    env = {}
    if approximate:
        baseml = find_tool("baseml")
        if not baseml:
            raise RuntimeError("BASEML (PAML) not found: conda install -c bioconda paml")
        # MCMCtree calls BASEML by name.
        env["PATH"] = os.path.dirname(baseml) + os.pathsep + os.environ.get("PATH", "")
        step1 = os.path.join(output_dir, "hessian")
        os.makedirs(step1, exist_ok=True)
        for f in ("alignment.phy", "tree.tre"):
            shutil.copy(os.path.join(output_dir, f), step1)
        with open(os.path.join(step1, "mcmctree.ctl"), "w", encoding="utf-8") as handle:
            handle.write(mcmctree_ctl(usedata=3, **common))
        run_tool("mcmctree", ["mcmctree.ctl"], step1, env=env)
        bv = os.path.join(step1, "out.BV")
        if not os.path.exists(bv) or os.path.getsize(bv) == 0:
            raise RuntimeError("BASEML wrote no out.BV.")
        shutil.copy(bv, os.path.join(output_dir, "in.BV"))
    with open(os.path.join(output_dir, "mcmctree.ctl"), "w", encoding="utf-8") as handle:
        handle.write(mcmctree_ctl(usedata=2 if approximate else 1, **common))
    run = run_tool("mcmctree", ["mcmctree.ctl"], output_dir, env=env)
    with open(os.path.join(output_dir, "mcmctree.log"), "w", encoding="utf-8") as handle:
        handle.write(run.stdout)
    out = open(os.path.join(output_dir, "out.txt"), encoding="utf-8").read()
    ages = [NodeAge(m.group(1), float(m.group(2)) * time_unit, float(m.group(5)) * time_unit, float(m.group(6)) * time_unit)
            for m in re.finditer(r"^(t_n\d+)\s+(-?[\d.]+)\s+\(\s*(-?[\d.]+),\s*(-?[\d.]+)\)\s+\(\s*(-?[\d.]+),\s*(-?[\d.]+)\)", out, re.M)]
    eff = re.findall(r"^Eff\s+(.+)$", out, re.M)
    min_eff = min((float(x) for x in eff[-1].split()), default=None) if eff else None
    fig = open(os.path.join(output_dir, "FigTree.tre"), encoding="utf-8").read()
    m = re.search(r"UTREE\s+\d+\s*=\s*(.+?;)", fig, re.S)
    if not m:
        raise RuntimeError("MCMCtree wrote no dated tree.")
    t = m.group(1)
    t = re.sub(r"\)\s*\[&95%HPD=\{\s*([\d.eE+-]+),\s*([\d.eE+-]+)\}\]",
               lambda x: f"){float(x.group(1)) * time_unit:.2f}-{float(x.group(2)) * time_unit:.2f}", t)
    t = re.sub(r":\s*([\d.eE+-]+)", lambda x: f":{float(x.group(1)) * time_unit:.4f}", t)
    chrono = os.path.join(output_dir, "dated_tree.nwk")
    with open(chrono, "w", encoding="utf-8") as handle:
        handle.write(re.sub(r"\s+", "", t) + "\n")
    with open(os.path.join(output_dir, "node_ages.tsv"), "w", encoding="utf-8") as handle:
        handle.write("node\tmean_Ma\thpd95_low_Ma\thpd95_high_Ma\n")
        handle.writelines(f"{a.node}\t{a.mean:.3f}\t{a.low:.3f}\t{a.high:.3f}\n" for a in ages)
    root = ages[0] if ages else None
    res = DatingResult("MCMCtree", chrono, output_dir, root.mean if root else None, (root.low, root.high) if root else None, ages,
                       files={"out": os.path.join(output_dir, "out.txt"), "mcmc": os.path.join(output_dir, "mcmc.txt"),
                              "figtree": os.path.join(output_dir, "FigTree.tre"), "ages": os.path.join(output_dir, "node_ages.tsv")})
    if min_eff is not None and min_eff < 0.1:
        res.notes.append(f"low efficiency of some parameters (Eff {min_eff:.3g}): run a longer chain")
    res.step = Step("mcmctree", "MCMCtree (PAML)", tool_version("mcmctree") or "4.10.10",
                    params={"clock": clock, "model": model, "alpha": alpha, "ncat": ncat, "approximate": approximate, "burnin": burnin,
                            "sample_freq": sample_freq, "samples": samples, "time_unit": time_unit, "root_max": root_max, "seed": seed,
                            "birth_death_sampling": [birth, death, sampling], "rate_mean": round(rate, 4),
                            "calibrations": [c.__dict__ for c in cals], "outgroup": [o for o in outgroup if o in tips]},
                    facts={"root_age": res.root_age, "root_hpd": res.root_hpd, "min_eff": min_eff, "taxa": len(tips)})
    if res.root_age is not None:
        log.info("MCMCtree: root %.2f Ma (95%% HPD %.2f–%.2f)", res.root_age, *res.root_hpd)
    return res


def r8s_nexus(rooted: Node, nsites: int, cals: list[Calibration], *, method: str = "pl", cross_validate: bool = False, smoothing: float = 1,
              cv_start: float = -1, cv_increment: float = 0.5, cv_steps: int = 8, time_guesses: int = 3, seed: int = 12345) -> str:
    if not any(c.fixed or c.max_age is not None for c in cals):
        raise ValueError("r8s needs a fixed age or a maximum age on at least one node.")
    lines, used = [], set()
    for c in cals:
        n = mrca(rooted, c.tips)
        if n is None or n.is_tip:
            raise ValueError(f"Calibration {c.name!r}: its tips are not in the tree.")
        name = re.sub(r"[^A-Za-z0-9_]", "_", c.name) or "node"
        if re.match(r"\d", name):
            name = "n_" + name
        while name in used:
            name += "_"
        used.add(name)
        lines.append(f"mrca {name} {n.children[0].tips()[0].name} {n.children[-1].tips()[0].name};")
        if c.fixed:
            lines.append(f"fixage taxon={name} age={c.min_age:g};")
        else:
            lines.append(f"constrain taxon={name}" + (f" min_age={c.min_age:g}" if c.min_age is not None else "")
                         + (f" max_age={c.max_age:g}" if c.max_age is not None else "") + ";")

    def w(n: Node) -> str:
        length = n.length if n.length is not None and n.length >= 0 and not math.isnan(n.length) else 0.0
        body = n.name if n.is_tip else "(" + ",".join(w(c) for c in n.children) + ")"
        return body if n.parent is None else f"{body}:{length:.10g}"

    cmds = [f"set num_time_guesses={time_guesses} seed={seed};"]
    if cross_validate and method == "pl":
        cmds.append(f"divtime method=pl algorithm=tn crossv=yes cvstart={cv_start} cvinc={cv_increment} cvnum={cv_steps};")
    else:
        if method == "pl":
            cmds.append(f"set smoothing={smoothing:g};")
        cmds += [f"divtime method={method} algorithm=tn;", "showage;", "describe plot=chrono_description;", "describe plot=rato_description;"]
    return "\n".join(["#NEXUS", "begin trees;", f"tree splace = [&R] {w(rooted)};", "end;", "begin r8s;",
                      f"blformat lengths=persite nsites={nsites} ulrate=no round=yes;", "collapse;", *lines, *cmds, "end;", ""])


def r8s(tree, nsites: int, calibrations, *, outgroup=(), output_dir: str = ".", method: str = "pl", cross_validate: bool = True,
        smoothing: float = 1, cv_start: float = -1, cv_increment: float = 0.5, cv_steps: int = 8, seed: int = 12345) -> DatingResult:
    """Dating with r8s on the branch lengths of ``tree`` (substitutions per
    site, multiplied by ``nsites``, the alignment length).

    Parameters
    ----------
    method:
        ``"pl"`` (penalized likelihood) or ``"lf"`` (strict clock,
        Langley–Fitch).
    cross_validate:
        Choose the smoothing by cross-validation over ``cv_steps`` values
        (log10 from ``cv_start`` by ``cv_increment``); if it fails (trees with
        many identical sequences, i.e. zero-length terminal branches),
        ``smoothing`` is used and a note says so.
    """
    output_dir = os.path.abspath(output_dir)
    os.makedirs(output_dir, exist_ok=True)
    cals = _calibrations(calibrations)
    rooted = rooted_binary(tree, outgroup)
    notes = []
    cv_rows = []
    if method == "pl" and cross_validate:
        with open(os.path.join(output_dir, "r8s_cv.nex"), "w", encoding="utf-8") as handle:
            handle.write(r8s_nexus(rooted, nsites, cals, cross_validate=True, cv_start=cv_start, cv_increment=cv_increment, cv_steps=cv_steps, seed=seed))
        # r8s always ends with exit code 1 (its main returns 1).
        cv = run_tool("r8s", ["-b", "-f", "r8s_cv.nex"], output_dir, ok_codes=(0, 1))
        with open(os.path.join(output_dir, "r8s_cv.log"), "w", encoding="utf-8") as handle:
            handle.write(cv.stdout)
        cv_rows = [(float(m.group(2)), float(m.group(4)), m.group(5) == "Good")
                   for m in re.finditer(r"^\s*(-?[\d.]+)\s+([\d.e+]+)\s+([\d.]+)\s+([\d.]+)\s+\((Good|Failed)\)", cv.stdout, re.M)]
        opt = re.search(r"Optimum:\s*(-?[\d.]+)\s+([\d.e+]+)", cv.stdout)
        if opt and any(ok for *_, ok in cv_rows):
            smoothing = float(opt.group(2))
        else:
            zero = "ZERO-LENGTH TERMINAL BRANCHES" in cv.stdout
            notes.append(f"cross-validation gave no optimum{' (zero-length terminal branches, e.g. identical sequences)' if zero else ''}: smoothing {smoothing:g} used")
    with open(os.path.join(output_dir, "r8s.nex"), "w", encoding="utf-8") as handle:
        handle.write(r8s_nexus(rooted, nsites, cals, method=method, smoothing=smoothing, seed=seed))
    run = run_tool("r8s", ["-b", "-f", "r8s.nex"], output_dir, ok_codes=(0, 1))
    log_path = os.path.join(output_dir, "r8s.log")
    with open(log_path, "w", encoding="utf-8") as handle:
        handle.write(run.stdout)

    def described(title: str) -> str | None:
        i = run.stdout.find(f"[{title} of tree")
        m = re.search(r"tree\s+\S+\s*=\s*(\(.*?;)", run.stdout[i:], re.S) if i >= 0 else None
        return re.sub(r"\s+", "", m.group(1)) if m else None

    chrono_text = described("TREE DESCRIPTION")
    root_age = tree_height(parse_newick(chrono_text)) if chrono_text else 0.0
    if not chrono_text or root_age <= 0:
        raise RuntimeError("r8s gave no dated tree (times unavailable; see r8s.log).")
    chrono = os.path.join(output_dir, "dated_tree.nwk")
    with open(chrono, "w", encoding="utf-8") as handle:
        handle.write(chrono_text + "\n")
    rato = described("RATO DESCRIPTION")
    files = {"log": log_path, "nexus": os.path.join(output_dir, "r8s.nex")}
    if rato:
        files["ratogram"] = os.path.join(output_dir, "ratogram.nwk")
        with open(files["ratogram"], "w", encoding="utf-8") as handle:
            handle.write(rato + "\n")
    codes = [l for l in run.stdout.splitlines() if re.fullmatch(r"\s*((PASSED|FAILED\(\d\))\s*)+", l)]
    passed = bool(codes) and "FAILED" not in codes[-1]
    used = re.findall(r"Reconstruction method:\s*(.+)", run.stdout)
    if method == "pl" and used and "Langley" in used[-1]:
        notes.append("penalized likelihood did not pass the gradient check: the ages are those of the clock (Langley–Fitch) r8s starts from")
    elif not passed:
        notes.append("the optimisation did not pass r8s's gradient check")
    for n in notes:
        log.warning("r8s: %s", n)
    res = DatingResult("r8s", chrono, output_dir, root_age, None, notes=notes, files=files)
    res.step = Step("r8s", "r8s", tool_version("r8s") or "1.81",
                    params={"method": method, "smoothing": smoothing if method == "pl" else None, "cross_validate": cross_validate,
                            "cv": [r[0] for r in cv_rows], "nsites": nsites, "calibrations": [c.__dict__ for c in cals],
                            "outgroup": [o for o in outgroup if o in set(rooted.tip_names())], "seed": seed},
                    facts={"root_age": root_age, "passed": passed, "notes": notes, "cv_ok": sum(ok for *_, ok in cv_rows)})
    log.info("r8s (%s%s): root %.2f Ma", method.upper(), f", smoothing {smoothing:g}" if method == "pl" else "", root_age)
    return res
