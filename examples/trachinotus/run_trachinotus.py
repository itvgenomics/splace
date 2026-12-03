"""The Trachinotus mitogenomes of the first case study, analysed with SPLACE's
Python package as a library: the 13 complete mitogenomes of the desktop
tutorial, plus T. mookalee (PX528615, sequenced by Balcázar et al. 2026, not
titled "complete genome" in GenBank) and the three outgroups of that study
(Caranx crysos, C. latus and Selar crumenophthalmus).

Steps: GenBank download → the 13 protein-coding genes (SPLACE's genome
pipeline, SynGenes names) → codon alignment and trimming by codons (genetic
code 2) → saturation by codon position (PhyKIT) → supermatrix partitioned by
gene and codon position → IQ-TREE (ModelFinder + merging, UFBoot, SH-aLRT)
rooted on the outgroups → methods text.

    conda activate splace_env
    python examples/trachinotus/run_trachinotus.py [output_dir]
"""
import json
import logging
import os
import sys

from Bio import Entrez

from splace import SplaceConfig, run
from splace.codon import codon_align, trim_alignment
from splace.methods import methods_text
from splace.phylo import ml_tree
from splace.saturation import saturation_test
from splace.sequences import read_fasta, write_fasta
from splace.steps import Step

INGROUP = ["OP056886.1", "PZ377771.1", "PZ310838.1", "PZ310837.1", "PZ310836.1", "PV818392.1", "NC_024184.1", "NC_024026.1",
           "NC_022707.1", "KJ556976.1", "KJ642220.1", "KJ184305.1", "KF356397.1", "PX528615.1"]
OUTGROUP = ["NC_057648.1", "NC_082556.1", "NC_023954.1"]  # Caranx crysos, Caranx latus, Selar crumenophthalmus
GENES = ["ATP6", "ATP8", "COI", "COII", "COIII", "CYTB", "ND1", "ND2", "ND3", "ND4", "ND4L", "ND5", "ND6"]


def main(out: str) -> None:
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(message)s")
    gb = os.path.join(out, "genbank")
    os.makedirs(gb, exist_ok=True)
    for acc in INGROUP + OUTGROUP:
        path = os.path.join(gb, f"{acc}.gb")
        if not os.path.exists(path):
            with Entrez.efetch(db="nuccore", id=acc, rettype="gbwithparts", retmode="text") as h, open(path, "w") as f:
                f.write(h.read())
    # 1. Genes with standard names (the genome pipeline, extraction only).
    res = run(SplaceConfig(input_dir=gb, output_dir=os.path.join(out, "pipeline"), gb_type="mt", genes=GENES, overwrite=True, threads=4))
    steps = [Step("input", "", None, facts={"sequences": len(INGROUP + OUTGROUP), "marker": "13 mitochondrial protein-coding genes"})]
    trimmed, sat = {}, {}
    for marker in sorted(res.markers):
        gene = os.path.splitext(os.path.basename(marker))[0]
        seqs = read_fasta(marker)
        a = codon_align(seqs, genetic_code=2, output_dir=os.path.join(out, "alignments"), name=gene, threads=4)
        t = trim_alignment(a, output_dir=os.path.join(out, "alignments"), name=gene)
        trimmed[gene] = read_fasta(t.alignment)
        r = saturation_test(t.alignment, output_dir=os.path.join(out, "saturation", gene), marker=gene)
        sat[gene] = {k: v.slope for k, v in r.subsets.items()} | {"verdicts": {k: v.verdict for k, v in r.subsets.items()}}
        steps += [a.step, t.step, r.step]
    # 2. Supermatrix: genes side by side, missing genes as '?', partitions by gene and codon position.
    taxa = sorted({k for s in trimmed.values() for k in s})
    matrix, parts, start = {k: "" for k in taxa}, {}, 1
    for gene, s in trimmed.items():
        n = len(next(iter(s.values())))
        for k in taxa:
            matrix[k] += s.get(k, "?" * n)
        for p in (1, 2, 3):
            parts[f"{gene}_pos{p}"] = f"{start + p - 1}-{start + n - 1}\\3"
        start += n
    sm = write_fasta(matrix, os.path.join(out, "supermatrix.fasta"))
    og = [k for k in taxa if any(k.startswith(acc.split(".")[0]) for acc in OUTGROUP)]
    ml = ml_tree(sm, output_dir=os.path.join(out, "ml_tree"), partitions=parts, model="MFP+MERGE", outgroup=og, threads=4)
    steps.append(ml.step)
    with open(os.path.join(out, "saturation.json"), "w") as f:
        json.dump(sat, f, indent=1)
    for lang in ("en", "pt"):
        with open(os.path.join(out, f"methods_{lang}.md"), "w") as f:
            f.write(methods_text(steps, lang) + "\n")
    with open(os.path.join(out, "splace_run.json"), "w") as f:
        json.dump({"steps": [s.to_dict() for s in steps], "taxa": taxa, "outgroup": og}, f, indent=1, default=str)
    print(ml.tree, ml.best_model, ml.log_likelihood)


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "trachinotus_results")
