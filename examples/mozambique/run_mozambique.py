"""The third case study of the SPLACE article: COI barcodes of 399 specimens
of marine and coastal fishes from Mozambique (Muhala et al. 2024, PLOS ONE
19: e0293345), downloaded from GenBank without their names
(docs/data/mozambique_coi_unidentified.fasta; the published names are in
docs/data/mozambique_coi_key.csv, used only to compare).

Steps, each a function of SPLACE's Python package:

  bold     identity by the BOLD ID engine            (splace.identify.bold_id)
  blast    identity by BLAST against GenBank          (splace.identify.blast)
           without the 399 records of the study itself, so each specimen is
           named by other records only
  phylo    codon alignment, trimming, saturation, ML tree, PTP, mPTP, GMYC,
           ASAP and ABGD
  summary  identifications compared with the published names, delimitation
           counts and the methods text

    conda activate splace_env
    python examples/mozambique/run_mozambique.py bold blast phylo summary
"""
import csv
import json
import logging
import os
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", ".."))

from splace.codon import codon_align, trim_alignment  # noqa: E402
from splace.delimitation import abgd, asap, delimitation_table, gmyc, mptp  # noqa: E402
from splace.identify import Hit, blast, bold_id, decide, gbif_accepted  # noqa: E402
from splace.methods import methods_text  # noqa: E402
from splace.phylo import ml_tree  # noqa: E402
from splace.saturation import saturation_test  # noqa: E402
from splace.sequences import read_fasta  # noqa: E402
from splace.steps import Step  # noqa: E402

DATA = os.path.join(HERE, "..", "..", "docs", "data")
OUT = os.path.join(HERE, "results")
SEQS = read_fasta(os.path.join(DATA, "mozambique_coi_unidentified.fasta"))
KEY = {f"{r['sample']}_COI": r for r in csv.DictReader(open(os.path.join(DATA, "mozambique_coi_key.csv"), encoding="utf-8"))}
OWN = {r["genbank_accession"].split(".")[0] for r in KEY.values()}
# Rays and sharks root the tree of the bony fishes (and are kept in the delimitation).
ELASMO = {"Dasyatidae", "Plesiobatidae", "Carcharhinidae", "Rhynchobatidae", "Rhinobatidae"}
OUTGROUP = [k for k, r in KEY.items() if r["family"] in ELASMO]


def compare(pub: str, r, acc: dict) -> str:
    """The identification against the published name: same species (by
    name or after GBIF synonyms), tied with another species at the top,
    another species of the genus, another genus, or below the threshold."""
    if not r.species:
        return "no hit"
    if r.verdict != "named":
        return "below 98%"
    a = lambda n: acc.get(n, n)  # noqa: E731
    if r.species == pub:
        return "same species"
    if a(r.species) == a(pub):
        return "same species (synonym)"
    if pub in r.alternatives or a(pub) in {a(x) for x in r.alternatives}:
        return "tie with another species"
    return "other species, same genus" if a(r.species).split()[0] == a(pub).split()[0] else "other genus"


def save_hits(hits: dict, path: str) -> None:
    with open(path, "w", encoding="utf-8") as f:
        json.dump({q: [h.__dict__ for h in hs] for q, hs in hits.items()}, f, indent=1)


def load_hits(path: str) -> dict:
    if not os.path.exists(path):
        return {}
    return {q: [Hit(**h) for h in hs] for q, hs in json.load(open(path, encoding="utf-8")).items()}


def stage_bold() -> None:
    t = time.time()
    save_hits(bold_id(SEQS), os.path.join(OUT, "hits_bold.json"))
    logging.info("BOLD ID engine: %.0f s", time.time() - t)


def stage_blast() -> None:
    t = time.time()
    hits = blast(SEQS, hitlist_size=50, chunk=20)
    # The study's own records are left out: the names come from other records.
    hits = {q: [h for h in hs if h.accession.split(".")[0] not in OWN] for q, hs in hits.items()}
    save_hits(hits, os.path.join(OUT, "hits_blast.json"))
    logging.info("BLAST: %.0f s", time.time() - t)


def stage_phylo() -> None:
    steps = []
    a = codon_align(SEQS, genetic_code=2, output_dir=os.path.join(OUT, "alignment"), name="COI", threads=8)
    t = trim_alignment(a, output_dir=os.path.join(OUT, "alignment"), name="COI")
    s = saturation_test(t.alignment, output_dir=os.path.join(OUT, "saturation"), marker="COI")
    og = [o for o in OUTGROUP if o in read_fasta(t.alignment)]
    ml = ml_tree(t.alignment, output_dir=os.path.join(OUT, "ml_tree"), partitions="codon", model="MFP+MERGE", outgroup=og, threads=8)
    steps += [a.step, t.step, s.step, ml.step]
    length = len(next(iter(read_fasta(t.alignment).values())))
    D = os.path.join(OUT, "delimitation")
    res = [
        mptp(ml.tree, model="single", outgroup=og, crop_outgroup=False, alignment=t.alignment, output_dir=os.path.join(D, "ptp")),
        mptp(ml.tree, model="multi", outgroup=og, crop_outgroup=False, alignment=t.alignment, output_dir=os.path.join(D, "mptp")),
        gmyc(ml.tree, seq_length=length, output_dir=os.path.join(D, "gmyc")),
        asap(t.alignment, distance="k2p", output_dir=os.path.join(D, "asap")),
        abgd(t.alignment, distance="k2p", slope=1.0, output_dir=os.path.join(D, "abgd")),
    ]
    delimitation_table(res, os.path.join(D, "delimitations.tsv"))
    steps += [d.step for d in res]
    with open(os.path.join(OUT, "phylo_steps.json"), "w", encoding="utf-8") as f:
        json.dump({"steps": [x.to_dict() for x in steps], "excluded": a.excluded, "sites": [t.length_before, t.length_after],
                   "saturation": {k: v.slope for k, v in s.subsets.items()}, "lnL": ml.log_likelihood, "model": ml.best_model,
                   "delimitations": {d.method: [sorted(x) for x in d.species] for d in res}}, f, indent=1, default=str)


def stage_summary() -> None:
    bold, gb = load_hits(os.path.join(OUT, "hits_bold.json")), load_hits(os.path.join(OUT, "hits_blast.json"))
    rows, ids = [], {}
    for q, seq in SEQS.items():
        ids[q] = decide(q, len(seq.replace("-", "")), bold.get(q, []) + gb.get(q, []))
    acc_path = os.path.join(OUT, "gbif_accepted.json")
    acc = json.load(open(acc_path, encoding="utf-8")) if os.path.exists(acc_path) else {}
    gbif_accepted([n for r in ids.values() for n in [r.species, *r.alternatives]] + [k["published_species"] for k in KEY.values()], cache=acc)
    json.dump(acc, open(acc_path, "w", encoding="utf-8"), indent=1, ensure_ascii=False)
    for q, seq in SEQS.items():
        r = ids[q]
        pub = KEY[q]["published_species"]
        top = r.species or ""
        status = compare(pub, r, acc)
        rows.append({"sample": q, "published": pub, "family": KEY[q]["family"], "identified": top, "identity": r.identity,
                     "verdict": r.verdict, "alternatives": "; ".join(r.alternatives), "sources": ",".join(r.sources), "comparison": status,
                     "bold_top": max(bold.get(q, []), key=lambda h: h.identity).species if bold.get(q) else "",
                     "genbank_top": max(gb.get(q, []), key=lambda h: h.identity).species if gb.get(q) else ""})
    with open(os.path.join(OUT, "identifications.tsv"), "w", encoding="utf-8", newline="") as f:
        w = csv.DictWriter(f, fieldnames=list(rows[0]), delimiter="\t")
        w.writeheader()
        w.writerows(rows)
    from collections import Counter
    c = Counter(r["comparison"] for r in rows)
    named = sum(r["verdict"] == "named" for r in rows)
    summary = {"specimens": len(rows), "published_species": len({r["published"] for r in rows}), "named_98": named, "comparison": dict(c),
               "sources_answered": {"bold": len(bold), "genbank": len(gb)}}
    ph = os.path.join(OUT, "phylo_steps.json")
    if os.path.exists(ph):
        p = json.load(open(ph, encoding="utf-8"))
        summary["delimitations"] = {k: len(v) for k, v in p["delimitations"].items()}
        steps = [Step("input", "", None, facts={"sequences": len(SEQS), "marker": "COI"}),
                 Step("identify", "BLAST + BOLD ID", None,
                      params={"sources": [s for s in ("genbank", "bold") if (gb if s == "genbank" else bold)], "asked": ["genbank", "bold"],
                              "same_species_identity": 98, "blast": {"database": "core_nt", "program": "megablast"},
                              "bold": {"database": "public.tax-derep"}},
                      facts={"queries": len(rows), "named": named,
                             "species": len({r["identified"] for r in rows if r["verdict"] == "named"})})] + [Step.from_dict(x) for x in p["steps"]]
        for lang in ("en", "pt"):
            with open(os.path.join(OUT, f"methods_{lang}.md"), "w", encoding="utf-8") as f:
                f.write(methods_text(steps, lang) + "\n")
    with open(os.path.join(OUT, "summary.json"), "w", encoding="utf-8") as f:
        json.dump(summary, f, indent=1)
    print(json.dumps(summary, indent=1))


if __name__ == "__main__":
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(message)s")
    os.makedirs(OUT, exist_ok=True)
    for stage in sys.argv[1:] or ["bold", "blast", "phylo", "summary"]:
        globals()[f"stage_{stage}"]()
