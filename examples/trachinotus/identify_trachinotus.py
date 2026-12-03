"""Identity of the Trachinotus mitogenomes (and outgroups) by their COI, as
step 2 of the desktop app: BLAST against GenBank (the record itself left out)
and the BOLD ID engine. Run after run_trachinotus.py.

    python examples/trachinotus/identify_trachinotus.py [results_dir]
"""
import csv
import json
import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
from splace.identify import blast, bold_id, decide, gbif_accepted  # noqa: E402
from splace.sequences import read_fasta  # noqa: E402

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


out = sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(os.path.abspath(__file__)), "results")
seqs = read_fasta(os.path.join(out, "pipeline", "markers_fasta", "COI.fasta"))
acc = {q: "_".join(q.split("_")[:2]) if q.startswith("NC_") else q.split("_")[0] for q in seqs}
names = {q: " ".join(q.split("_")[-2:]) for q in seqs}
cache = os.path.join(out, "identity_hits.json")
if os.path.exists(cache):
    from splace.identify import Hit
    raw = json.load(open(cache, encoding="utf-8"))
    b = {q: [Hit(**h) for h in hs] for q, hs in raw["bold"].items()}
    g = {q: [Hit(**h) for h in hs] for q, hs in raw["genbank"].items()}
else:
    b = bold_id(seqs)
    g = blast(seqs, hitlist_size=50)
    json.dump({k: {q: [h.__dict__ for h in hs] for q, hs in v.items()} for k, v in (("bold", b), ("genbank", g))}, open(cache, "w"), indent=1)
ids = {q: decide(q, len(s), b.get(q, []) + [h for h in g.get(q, []) if h.accession.split(".")[0] != acc[q]]) for q, s in seqs.items()}
accepted = gbif_accepted([n for r in ids.values() for n in [r.species, *r.alternatives]] + list(names.values()))
rows = []
for q, s in seqs.items():
    r = ids[q]
    pub, top = names[q], r.species or ""
    rows.append({"record": q, "name": pub, "identified": top, "identity": r.identity, "verdict": r.verdict,
                 "alternatives": "; ".join(r.alternatives), "sources": ",".join(r.sources),
                 "comparison": compare(pub, r, accepted)})
with open(os.path.join(out, "identifications.tsv"), "w", newline="", encoding="utf-8") as f:
    w = csv.DictWriter(f, fieldnames=list(rows[0]), delimiter="\t")
    w.writeheader()
    w.writerows(rows)
print(json.dumps(rows, indent=1, ensure_ascii=False))
