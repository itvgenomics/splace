"""Subcommands of ``splace``: each analysis on its own, with the data as
arguments, and the whole barcoding workflow. Every subcommand writes
``splace_run.json`` (the steps, programs and versions) and the methods text
(``methods_<lang>.md``) in its output folder.

    splace tools [--install]
    splace bold Selene Trachinotus --markers COI-5P -o bold.fasta
    splace identify barcodes.fasta -o identifications.tsv
    splace align barcodes.fasta --genetic-code 2 --trim trimal -o aln
    splace saturation aln/COI_trimmed.fasta -o sat
    splace tree aln/COI_trimmed.fasta --partitions codon --outgroup MZ102,MZ103 -o ml
    splace mrbayes aln/COI_trimmed.fasta --partitions codon --generations 2000000 -o bayes
    splace delimit mptp --tree ml/splace.treefile --alignment aln/COI_trimmed.fasta --outgroup MZ102 -o mptp
    splace delimit asap --alignment aln/COI_trimmed.fasta -o asap
    splace date mcmctree --tree ml/splace.treefile --alignment aln/COI_trimmed.fasta --calibration root:MZ102,MZ005:20:40 -o mcmctree
    splace date r8s --tree ml/splace.treefile --nsites 543 --calibration root:MZ102,MZ005:30:30 -o r8s
    splace barcode barcodes.fasta --genetic-code 2 --outgroup MZ102,MZ103 -o barcoding
    splace methods barcoding/splace_run.json --lang pt

The genome pipeline (NCBI/GenBank → genes → MAFFT → trimAl → IQ-TREE) is
``splace [options]`` or ``splace genomes [options]``.
"""
from __future__ import annotations

import argparse
import json
import logging
import os
import sys
import time

import yaml

from . import __version__
from .steps import Step

COMMANDS = ("tools", "bold", "identify", "align", "saturation", "tree", "mrbayes", "delimit", "date", "barcode", "methods")


def _list(text: str | None) -> list[str]:
    return [x.strip() for x in (text or "").split(",") if x.strip()]


def _save(out_dir: str, command: str, steps: list[Step], languages=("en", "pt", "es"), extra: dict | None = None) -> None:
    from .methods import methods_text
    os.makedirs(out_dir, exist_ok=True)
    with open(os.path.join(out_dir, "splace_run.json"), "w", encoding="utf-8") as handle:
        json.dump({"splace": __version__, "command": command, "finished": time.strftime("%Y-%m-%dT%H:%M:%S%z"),
                   "steps": [s.to_dict() for s in steps], **(extra or {})}, handle, indent=2, ensure_ascii=False, default=str)
    for lang in languages:
        with open(os.path.join(out_dir, f"methods_{lang}.md"), "w", encoding="utf-8") as handle:
            handle.write(methods_text(steps, lang) + "\n")
    logging.info("Methods text: %s", os.path.join(out_dir, "methods_<lang>.md"))


def build_parser() -> argparse.ArgumentParser:
    p = argparse.ArgumentParser(prog="splace", description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--version", action="version", version=f"splace {__version__}")
    p.add_argument("--quiet", action="store_true", help="Only warnings and errors.")
    sub = p.add_subparsers(dest="command", required=True)

    s = sub.add_parser("tools", help="List the programs SPLACE uses (path and version); --install adds those conda lacks.")
    s.add_argument("--install", nargs="*", metavar="PROGRAM", help="Install mptp, lsd2, asap, abgd and r8s (or the ones named).")
    s.add_argument("--bin-dir", help="Where --install puts them (default: $CONDA_PREFIX/bin or ~/.splace/bin).")

    s = sub.add_parser("bold", help="Download public BOLD records of taxa (BOLD v5 portal API).")
    s.add_argument("taxa", nargs="+", help="Taxon names of any rank (quote names with spaces).")
    s.add_argument("--markers", default="COI-5P", help="BOLD marker codes, comma-separated (default COI-5P; 'all' keeps every marker).")
    s.add_argument("-o", "--output", required=True, help="FASTA file written.")
    s.add_argument("--table", help="TSV with the records' fields (species, BIN, country, coordinates…).")
    s.add_argument("--header", default="{processid}_{species}", help="FASTA header template (fields of the records).")
    s.add_argument("--exclude-genbank", action="store_true", help="Drop the records BOLD mirrors from GenBank.")
    s.add_argument("--min-length", type=int, default=0, help="Drop sequences shorter than this.")

    s = sub.add_parser("identify", help="Identity of each sequence by BLAST (GenBank) and the BOLD ID engine.")
    s.add_argument("fasta")
    s.add_argument("-o", "--output", required=True, help="TSV of the identifications.")
    s.add_argument("--sources", default="genbank,bold", help="genbank and/or bold (default both).")
    s.add_argument("--identity", type=float, default=98.0, help="Identity (%%) from which the best hit names the sequence (default 98).")
    s.add_argument("--blast-db", default="core_nt", help="BLAST database (core_nt, nt, refseq_select_rna…).")
    s.add_argument("--bold-db", default="public.tax-derep", help="BOLD ID engine database (public.tax-derep, species, public.plants, public.fungi…).")

    s = sub.add_parser("align", help="Codon-aware alignment (frame, translation, MAFFT --amino, trimAl -backtrans) and trimming by codons.")
    s.add_argument("fasta")
    s.add_argument("-o", "--output-dir", required=True)
    s.add_argument("--name", default="marker", help="Name of the marker (file names).")
    s.add_argument("--genetic-code", type=int, default=1, help="NCBI genetic code (2 vertebrate mt, 5 invertebrate mt, 11 plastid…).")
    s.add_argument("--trim", choices=["trimal", "clipkit", "none"], default="trimal")
    s.add_argument("--trimal-method", default="-automated1")
    s.add_argument("--clipkit-mode", default="smart-gap")
    s.add_argument("--strategy", default="--auto", help="MAFFT strategy (quote options with spaces).")
    s.add_argument("--try-reverse", action="store_true", help="Also look for the frame on the reverse complement.")
    s.add_argument("-t", "--threads", type=int, default=4)

    s = sub.add_parser("saturation", help="Saturation test by codon position with PhyKIT (IQ-TREE trees).")
    s.add_argument("alignment")
    s.add_argument("-o", "--output-dir", required=True)
    s.add_argument("--name", default="marker")
    s.add_argument("--frame", type=int, default=0, help="Codon position of the first column minus 1 (0 for codon alignments).")
    s.add_argument("--non-coding", action="store_true", help="Test all sites only (rRNA, non-coding markers).")
    s.add_argument("--model", default="GTR+G")
    s.add_argument("--exclude-gaps", action="store_true")

    for name, help_ in (("tree", "Maximum-likelihood tree by IQ-TREE."), ("mrbayes", "Bayesian tree by MrBayes.")):
        s = sub.add_parser(name, help=help_)
        s.add_argument("alignment")
        s.add_argument("-o", "--output-dir", required=True)
        s.add_argument("--partitions", default=None, help="'codon' (by codon position) or a NEXUS/RAxML partition file.")
        s.add_argument("--outgroup", default="", help="Tips that root the tree, comma-separated.")
        s.add_argument("--seed", type=int, default=12345)
        s.add_argument("-t", "--threads", default="AUTO" if name == "tree" else "1")
        if name == "tree":
            s.add_argument("--model", default="MFP+MERGE")
            s.add_argument("--ufboot", type=int, default=1000)
            s.add_argument("--alrt", type=int, default=1000)
            s.add_argument("--extra", default="", help="Other IQ-TREE options (quoted).")
        else:
            s.add_argument("--model", default="modelfinder", help="'modelfinder' (--mset mrbayes) or one model (GTR+I+G, HKY+G…).")
            s.add_argument("--generations", type=int, default=1_000_000)
            s.add_argument("--runs", type=int, default=2)
            s.add_argument("--chains", type=int, default=4)
            s.add_argument("--sample-freq", type=int, default=1000)
            s.add_argument("--burnin", type=float, default=0.25)
            s.add_argument("--stop-rule", action="store_true", help="Stop when the ASDSF falls below --stop-value.")
            s.add_argument("--stop-value", type=float, default=0.01)

    s = sub.add_parser("delimit", help="Species delimitation: ptp, mptp, gmyc (tree), asap, abgd (alignment).")
    s.add_argument("method", choices=["ptp", "mptp", "gmyc", "asap", "abgd"])
    s.add_argument("-o", "--output-dir", required=True)
    s.add_argument("--tree", help="ML tree (ptp, mptp, gmyc).")
    s.add_argument("--alignment", help="Alignment (asap, abgd; for mptp the minimum branch length; for gmyc its length).")
    s.add_argument("--outgroup", default="")
    s.add_argument("--distance", default="k2p", choices=["k2p", "jc69", "tn93", "p"])
    s.add_argument("--abgd-slope", type=float, default=1.5, help="ABGD relative gap width X (1.0 when a barcode gap is expected).")
    s.add_argument("--pvalue", type=float, default=None, help="Significance of the LRT (mPTP 0.001, GMYC 0.01).")

    s = sub.add_parser("date", help="Molecular dating with MCMCtree (PAML) or r8s.")
    s.add_argument("program", choices=["mcmctree", "r8s"])
    s.add_argument("-o", "--output-dir", required=True)
    s.add_argument("--tree", required=True, help="ML tree (Newick).")
    s.add_argument("--alignment", help="Alignment (MCMCtree; for r8s its length).")
    s.add_argument("--nsites", type=int, help="Sites of the alignment (r8s, without --alignment).")
    s.add_argument("--calibration", action="append", default=[], help="name:tipA,tipB:min:max in Ma (repeat; empty min or max allowed).")
    s.add_argument("--outgroup", default="")
    s.add_argument("--clock", default="independent", choices=["strict", "independent", "correlated"])
    s.add_argument("--model", default="HKY85", choices=["JC69", "K80", "F81", "F84", "HKY85", "GTR"])
    s.add_argument("--exact", action="store_true", help="MCMCtree: exact likelihood instead of the approximate one.")
    s.add_argument("--root-max", type=float, help="MCMCtree: maximum root age (Ma) when no calibration bounds the root.")
    s.add_argument("--burnin", type=int, default=20000)
    s.add_argument("--sample-freq", type=int, default=100)
    s.add_argument("--samples", type=int, default=20000)
    s.add_argument("--time-unit", type=float, default=100)
    s.add_argument("--method", default="pl", choices=["pl", "lf"], help="r8s: penalized likelihood or strict clock.")
    s.add_argument("--smoothing", type=float, default=1.0, help="r8s: smoothing without (or when) cross-validation (fails).")
    s.add_argument("--no-cv", action="store_true", help="r8s: do not cross-validate the smoothing.")
    s.add_argument("--seed", type=int, default=12345)

    s = sub.add_parser("barcode", help="The whole barcoding workflow from a FASTA of one coding marker.")
    s.add_argument("fasta", nargs="?")
    s.add_argument("-o", "--output-dir", default=None)
    s.add_argument("--run-config", help="YAML with these options (fasta, output_dir, genetic_code, outgroup, delimit…).")
    s.add_argument("--marker", default=None)
    s.add_argument("--genetic-code", type=int, default=None)
    s.add_argument("--no-identify", action="store_true", help="Skip BLAST/BOLD (no internet).")
    s.add_argument("--identity", type=float, default=None)
    s.add_argument("--trim", choices=["trimal", "clipkit", "none"], default=None)
    s.add_argument("--no-saturation", action="store_true")
    s.add_argument("--outgroup", default=None)
    s.add_argument("--delimit", default=None, help="Comma-separated: ptp,mptp,gmyc,asap,abgd (default all).")
    s.add_argument("--distance", default=None)
    s.add_argument("--abgd-slope", type=float, default=None)
    s.add_argument("--bayes", action="store_true", help="Also a MrBayes tree.")
    s.add_argument("--bayes-generations", type=int, default=None)
    s.add_argument("--calibration", action="append", default=[], help="name:tipA,tipB:min:max (Ma) for --dating.")
    s.add_argument("--dating", default=None, help="mcmctree and/or r8s, comma-separated.")
    s.add_argument("--root-max", type=float, default=None)
    s.add_argument("-t", "--threads", type=int, default=None)

    s = sub.add_parser("methods", help="Methods text of finished runs (their splace_run.json), to paste into a paper.")
    s.add_argument("runs", nargs="+", help="splace_run.json files or the folders that hold them.")
    s.add_argument("--lang", default="en", choices=["en", "pt", "es"])
    s.add_argument("-o", "--output", help="Write to this file instead of the screen.")
    return p


def _run(args: argparse.Namespace) -> int:
    cmd = args.command
    if cmd == "tools":
        from .tools import tools_report
        if args.install is not None:
            from .install_extras import EXTRAS, install
            for n, path in install(args.install or list(EXTRAS), args.bin_dir).items():
                print(f"{n:6} {path}")
        print(tools_report())
        return 0
    if cmd == "bold":
        from .bold import bold_table, bold_to_fasta, fetch_bold
        markers = [] if args.markers.lower() == "all" else _list(args.markers)
        r = fetch_bold(args.taxa, markers, exclude_genbank=args.exclude_genbank, min_length=args.min_length)
        bold_to_fasta(r.records, args.output, args.header)
        if args.table:
            bold_table(r.records, args.table)
        _save(os.path.dirname(os.path.abspath(args.output)), "bold", [r.step])
        print(f"{len(r.records)} records → {args.output}")
        return 0
    if cmd == "identify":
        from .identify import identification_table, identify
        r = identify(args.fasta, sources=_list(args.sources), same_species_identity=args.identity,
                     blast_options={"database": args.blast_db}, bold_options={"database": args.bold_db})
        identification_table(r, args.output)
        _save(os.path.dirname(os.path.abspath(args.output)), "identify", [r.step])
        print(f"{r.step.facts['named']} of {r.step.facts['queries']} named → {args.output}")
        return 0
    if cmd == "align":
        from .codon import codon_align, trim_alignment
        a = codon_align(args.fasta, genetic_code=args.genetic_code, output_dir=args.output_dir, name=args.name, threads=args.threads,
                        mafft_strategy=args.strategy, try_reverse=args.try_reverse)
        steps = [a.step]
        final = a.alignment
        if args.trim != "none":
            t = trim_alignment(a, method=args.trim, trimal_method=args.trimal_method, clipkit_mode=args.clipkit_mode, output_dir=args.output_dir, name=args.name)
            steps.append(t.step)
            final = t.alignment
        if a.excluded:
            with open(os.path.join(args.output_dir, f"{args.name}_excluded.tsv"), "w", encoding="utf-8") as h:
                h.writelines(f"{k}\t{v}\n" for k, v in a.excluded.items())
        _save(args.output_dir, "align", steps)
        print(final)
        return 0
    if cmd == "saturation":
        from .saturation import saturation_test
        r = saturation_test(args.alignment, output_dir=args.output_dir, marker=args.name, frame=args.frame, coding=not args.non_coding,
                            model=args.model, exclude_gaps=args.exclude_gaps)
        r.table(os.path.join(args.output_dir, "saturation.tsv"))
        _save(args.output_dir, "saturation", [r.step])
        print(json.dumps(r.slopes), "—", r.recommendation)
        return 0
    if cmd in ("tree", "mrbayes"):
        from .phylo import ml_tree, mrbayes
        parts = args.partitions
        if parts and parts != "codon":
            text = open(parts, encoding="utf-8").read()
            import re
            parts = dict(re.findall(r"charset\s+(\S+)\s*=\s*([^;]+);", text, re.I)) or \
                dict((m[1].strip(), m[2].strip()) for m in re.findall(r"^\s*([^,=]+),\s*([^=\s]+)\s*=\s*(.+)$", text, re.M))
        og = _list(args.outgroup)
        if cmd == "tree":
            r = ml_tree(args.alignment, output_dir=args.output_dir, model=args.model, partitions=parts, ufboot=args.ufboot, alrt=args.alrt,
                        outgroup=og, threads=args.threads, seed=args.seed, extra=args.extra)
        else:
            r = mrbayes(args.alignment, output_dir=args.output_dir, partitions=parts, model=args.model, generations=args.generations, runs=args.runs,
                        chains=args.chains, sample_freq=args.sample_freq, burnin=args.burnin, seed=args.seed, outgroup=og, stop_rule=args.stop_rule,
                        stop_value=args.stop_value, threads=int(args.threads) if str(args.threads).isdigit() else 1)
        _save(args.output_dir, cmd, [r.step])
        print(r.tree)
        return 0
    if cmd == "delimit":
        from .delimitation import abgd, asap, delimitation_table, gmyc, mptp
        from .sequences import read_sequences
        og = _list(args.outgroup)
        m = args.method
        if m in ("ptp", "mptp", "gmyc") and not args.tree:
            raise SystemExit(f"{m} needs --tree")
        if m in ("asap", "abgd") and not args.alignment:
            raise SystemExit(f"{m} needs --alignment")
        if m in ("ptp", "mptp"):
            d = mptp(args.tree, model="single" if m == "ptp" else "multi", outgroup=og, alignment=args.alignment, output_dir=args.output_dir,
                     **({"pvalue": args.pvalue} if args.pvalue else {}))
        elif m == "gmyc":
            n = len(next(iter(read_sequences(args.alignment).values()))) if args.alignment else 1000
            d = gmyc(args.tree, outgroup=og, seq_length=n, output_dir=args.output_dir, **({"pvalue": args.pvalue} if args.pvalue else {}))
        elif m == "asap":
            d = asap(args.alignment, distance=args.distance, output_dir=args.output_dir)
        else:
            d = abgd(args.alignment, distance=args.distance, slope=args.abgd_slope, output_dir=args.output_dir)
        delimitation_table([d], os.path.join(args.output_dir, "species.tsv"))
        _save(args.output_dir, "delimit", [d.step])
        print(f"{d.method}: {len(d.species)} species → {os.path.join(args.output_dir, 'species.tsv')}")
        return 0
    if cmd == "date":
        from .dating import mcmctree, r8s
        from .sequences import read_sequences
        og = _list(args.outgroup)
        if not args.calibration:
            raise SystemExit("Give at least one --calibration name:tipA,tipB:min:max")
        if args.program == "mcmctree":
            if not args.alignment:
                raise SystemExit("mcmctree needs --alignment")
            d = mcmctree(args.tree, args.alignment, args.calibration, outgroup=og, output_dir=args.output_dir, clock=args.clock, model=args.model,
                         approximate=not args.exact, burnin=args.burnin, sample_freq=args.sample_freq, samples=args.samples, time_unit=args.time_unit,
                         root_max=args.root_max, seed=args.seed)
        else:
            n = args.nsites or (len(next(iter(read_sequences(args.alignment).values()))) if args.alignment else None)
            if not n:
                raise SystemExit("r8s needs --alignment or --nsites")
            d = r8s(args.tree, n, args.calibration, outgroup=og, output_dir=args.output_dir, method=args.method, cross_validate=not args.no_cv,
                    smoothing=args.smoothing, seed=args.seed)
        _save(args.output_dir, "date", [d.step])
        print(f"{d.method}: root {d.root_age:.2f} Ma → {d.chronogram}")
        return 0
    if cmd == "barcode":
        from .barcoding import barcode
        cfg = {}
        if args.run_config:
            with open(args.run_config, encoding="utf-8") as h:
                cfg = {str(k).replace("-", "_"): v for k, v in (yaml.safe_load(h) or {}).items()}
            base = os.path.dirname(os.path.abspath(args.run_config))
            for k in ("fasta", "output_dir"):
                if isinstance(cfg.get(k), str) and not os.path.isabs(cfg[k]):
                    cfg[k] = os.path.join(base, cfg[k])
        given = {"fasta": args.fasta, "output_dir": args.output_dir, "marker": args.marker, "genetic_code": args.genetic_code,
                 "same_species_identity": args.identity, "trim": args.trim, "outgroup": _list(args.outgroup) if args.outgroup else None,
                 "delimit": _list(args.delimit) if args.delimit else None, "distance": args.distance, "abgd_slope": args.abgd_slope,
                 "bayes_generations": args.bayes_generations, "dating": _list(args.dating) if args.dating else None, "root_max": args.root_max,
                 "threads": args.threads, "calibrations": args.calibration or None}
        cfg.update({k: v for k, v in given.items() if v is not None})
        if args.no_identify:
            cfg["identify"] = False
        if args.no_saturation:
            cfg["saturation"] = False
        if args.bayes:
            cfg["bayes"] = True
        fasta = cfg.pop("fasta", None)
        if not fasta:
            raise SystemExit("Give the FASTA file (or fasta: in --run-config).")
        cfg.setdefault("output_dir", "splace_barcoding")
        r = barcode(fasta, **cfg)
        for k, d in r.delimitations.items():
            print(f"{k:5} {len(d.species)} species")
        print(f"Methods text: {r.files.get('methods_en')}")
        return 0
    if cmd == "methods":
        from .methods import methods_text
        steps = []
        for path in args.runs:
            f = os.path.join(path, "splace_run.json") if os.path.isdir(path) else path
            with open(f, encoding="utf-8") as h:
                steps += json.load(h).get("steps", [])
        text = methods_text(steps, args.lang)
        if args.output:
            with open(args.output, "w", encoding="utf-8") as h:
                h.write(text + "\n")
        else:
            print(text)
        return 0
    raise SystemExit(f"Unknown command {cmd}")


def main(argv: list[str]) -> int:
    args = build_parser().parse_args(argv)
    logging.basicConfig(level=logging.WARNING if args.quiet else logging.INFO, format="%(asctime)s - %(levelname)s - %(message)s",
                        datefmt="%Y/%m/%d - %H:%M:%S")
    from .tools import ToolError
    try:
        return _run(args)
    except (ToolError, ValueError, RuntimeError, FileNotFoundError) as exc:
        logging.error(str(exc))
        return 1
    except KeyboardInterrupt:
        logging.error("Interrupted.")
        return 130
