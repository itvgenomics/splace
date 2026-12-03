"""Identity of sequences: BLAST against GenBank (NCBI's web BLAST,
``blastn``/``megablast`` on ``core_nt``) and the BOLD ID engine v5
(``id.boldsystems.org``) for COI, as in the desktop app.

    >>> from splace.identify import identify
    >>> ids = identify("barcodes.fasta")              # both sources
    >>> for name, r in ids.results.items():
    ...     print(name, r.species, r.identity, r.verdict)

A query is named when its best hit reaches ``same_species_identity`` (98%
by default, the usual threshold for COI barcodes); among the species within
0.5% of the best, the one found by both sources and then the one with more
hits is chosen, and the others are kept as ``alternatives``.
"""
from __future__ import annotations

import csv
import json
import logging
import re
import time
from dataclasses import dataclass, field
from typing import Iterable, Sequence

import requests

from .sequences import SequencesLike, read_sequences, ungap
from .steps import Step

log = logging.getLogger("splace")

BLAST_URL = "https://blast.ncbi.nlm.nih.gov/Blast.cgi"
BOLD_ID_URL = "https://id.boldsystems.org"
USER_AGENT = "SPLACE/4 (https://github.com/itvgenomics/splace)"


@dataclass
class Hit:
    source: str  # "genbank" or "bold"
    species: str
    accession: str
    identity: float
    align_length: int
    title: str = ""
    evalue: float | None = None


@dataclass
class Identification:
    """The answer for one query."""

    query: str
    length: int
    hits: list[Hit] = field(default_factory=list)
    species: str = ""
    identity: float | None = None
    sources: list[str] = field(default_factory=list)
    verdict: str = "no hit"
    alternatives: list[str] = field(default_factory=list)


def binomial(name: str) -> str:
    """``Genus species`` of a scientific name (subspecies, authors and
    ``cf.``/``aff.`` qualifiers removed; ``sp.`` names kept as they are)."""
    words = re.sub(r"\s+", " ", name.replace("_", " ")).strip().split(" ")
    words = [w for w in words if w.lower() not in {"cf.", "cf", "aff.", "aff"}]
    if len(words) >= 2 and words[1].lower() in {"sp.", "sp"}:
        return " ".join(words[:3])
    return " ".join(words[:2])


def _session() -> requests.Session:
    s = requests.Session()
    s.headers["User-Agent"] = USER_AGENT
    return s


def _send(s: requests.Session, method: str, url: str, **kw) -> str:
    for attempt in range(1, 4):
        try:
            r = s.request(method, url, timeout=300, **kw)
            if r.status_code == 200:
                return r.text
            if r.status_code < 500 and r.status_code != 429:
                raise requests.HTTPError(f"HTTP {r.status_code}: {r.text[:200]}")
        except requests.ConnectionError:
            if attempt >= 3:
                raise
        time.sleep(3 * attempt)
    raise requests.HTTPError(f"{url} did not answer")


def blast(sequences: SequencesLike, *, database: str = "core_nt", program: str = "megablast", hitlist_size: int = 25,
          expect: float = 0.05, entrez_query: str = "", min_coverage: float = 0.8, chunk: int = 40,
          session: requests.Session | None = None) -> dict[str, list[Hit]]:
    """BLAST hits of each sequence against GenBank (NCBI web BLAST).

    Queries go in submissions of ``chunk``; NCBI asks for no more than one
    submission every 10 seconds, which is respected. Hits covering less than
    ``min_coverage`` of the query are dropped."""
    seqs = {k: ungap(v) for k, v in read_sequences(sequences).items()}
    s = session or _session()
    out: dict[str, list[Hit]] = {}
    names = list(seqs)
    for i in range(0, len(names), chunk):
        part = names[i:i + chunk]
        fasta = "\n".join(f">{n}\n{seqs[n]}" for n in part)
        data = {"CMD": "Put", "PROGRAM": "blastn", "DATABASE": database, "HITLIST_SIZE": hitlist_size,
                "EXPECT": expect, "TOOL": "splace", "QUERY": fasta}
        if program == "megablast":
            data["MEGABLAST"] = "on"
        if entrez_query.strip():
            data["ENTREZ_QUERY"] = entrez_query.strip()
        put = _send(s, "POST", BLAST_URL, data=data)
        rid = re.search(r"RID = (\w+)", put)
        rtoe = int(m.group(1)) if (m := re.search(r"RTOE = (\d+)", put)) else 30
        if not rid:
            raise requests.HTTPError("BLAST did not return a request id (RID)")
        rid = rid.group(1)
        log.info("BLAST %d/%d: RID %s, ~%ds", i // chunk + 1, (len(names) + chunk - 1) // chunk, rid, rtoe)
        time.sleep(max(rtoe, 20))
        for polls in range(40):
            info = _send(s, "GET", BLAST_URL, params={"CMD": "Get", "FORMAT_OBJECT": "SearchInfo", "RID": rid})
            status = m.group(1) if (m := re.search(r"Status=(\w+)", info)) else "UNKNOWN"
            if status == "READY":
                break
            if status != "WAITING":
                raise requests.HTTPError(f"BLAST {rid}: {status}")
            time.sleep(60)
        # NCBI sometimes answers READY before the JSON is there (an empty or
        # HTML body): asked again, three times, a minute apart.
        for attempt in range(4):
            body = _send(s, "GET", BLAST_URL, params={"CMD": "Get", "RID": rid, "FORMAT_TYPE": "JSON2_S"})
            try:
                res = json.loads(body)
                break
            except ValueError:
                if attempt == 3:
                    raise requests.HTTPError(f"BLAST {rid}: the results did not come as JSON")
                time.sleep(60)
        for o in res.get("BlastOutput2", []):
            search = ((o.get("report") or {}).get("results") or {}).get("search") or {}
            q = search.get("query_title", "")
            qlen = int(search.get("query_len") or 0)
            hits = out.setdefault(q, [])
            for h in search.get("hits", []):
                hsps = h.get("hsps") or []
                if not hsps:
                    continue
                hsp = hsps[0]
                length = int(hsp["align_len"])
                if qlen and length / qlen < min_coverage:
                    continue
                identity = 100 * int(hsp["identity"]) / length
                # core_nt merges identical sequences into one hit with
                # several descriptions: each one counts.
                for d in h.get("description", []):
                    name = d.get("sciname") or ""
                    if name:
                        hits.append(Hit("genbank", binomial(name), d.get("accession", ""), identity, length,
                                        d.get("title", ""), hsp.get("evalue")))
        if i + chunk < len(names):
            time.sleep(10)
    return out


def bold_id(sequences: SequencesLike, *, database: str = "public.tax-derep", min_identity: float = 0.9,
            min_overlap: int = 100, max_hits: int = 25, chunk: int = 100,
            session: requests.Session | None = None) -> dict[str, list[Hit]]:
    """Hits of each sequence in the BOLD ID engine v5 (COI; ``public.plants``
    for rbcL/matK, ``public.fungi`` for ITS)."""
    seqs = {k: ungap(v) for k, v in read_sequences(sequences).items()}
    s = session or _session()
    out: dict[str, list[Hit]] = {}
    names = list(seqs)
    for i in range(0, len(names), chunk):
        part = names[i:i + chunk]
        fasta = "\n".join(f">{n}\n{seqs[n]}" for n in part)
        sub = json.loads(_send(s, "POST", f"{BOLD_ID_URL}/submission",
                               params={"db": database, "mi": min_identity, "mo": min_overlap, "maxh": max_hits, "order": 3},
                               files={"fasta_file": ("submitted.fas", fasta, "text/plain")}))
        sid = sub.get("sub_id")
        if not sid:
            raise requests.HTTPError("BOLD did not return a submission id")
        for polls in range(91):
            time.sleep(5 if polls == 0 else 10)
            st = json.loads(_send(s, "GET", f"{BOLD_ID_URL}/submission/status/{requests.utils.quote(sid, safe='')}"))
            if st.get("status") == "complete":
                break
        else:
            raise requests.HTTPError("BOLD did not finish in 15 minutes")
        jsonl = _send(s, "GET", f"{BOLD_ID_URL}/submission/results/{requests.utils.quote(sid, safe='')}")
        for line in jsonl.splitlines():
            if not line.strip():
                continue
            r = json.loads(line)
            hits = out.setdefault(r.get("seqid", ""), [])
            for key, v in (r.get("results") or {}).items():
                sp = ((v.get("taxonomy") or {}).get("species") or "")
                if not sp:
                    continue
                parts = key.split("|")
                hits.append(Hit("bold", binomial(sp), parts[0], float(v.get("pident") or 0), int(v.get("length") or 0),
                                " · ".join(x for x in parts[:3] if x), v.get("evalue")))
    return out


GBIF_MATCH = "https://api.gbif.org/v1/species/match"


def gbif_accepted(names: Iterable[str], *, session: requests.Session | None = None, cache: dict | None = None) -> dict[str, str]:
    """Accepted species name of each name in the GBIF Backbone (species
    match): a synonym returns its accepted species, a name GBIF does not
    know returns itself. As step 2 of the desktop app, a hit filed under a
    synonym then counts for the accepted species.

        >>> gbif_accepted(["Himantura gerrardi"])   # {'Himantura gerrardi': 'Maculabatis gerrardi'}
    """
    s = session or requests.Session()
    out = {} if cache is None else cache
    for name in sorted({binomial(n) for n in names if n}):
        if name in out:
            continue
        accepted = name
        try:
            r = s.get(GBIF_MATCH, params={"name": name, "rank": "SPECIES", "strict": "true"}, timeout=30)
            r.raise_for_status()
            j = r.json()
            if j.get("matchType") in ("EXACT", "FUZZY") and j.get("species"):
                accepted = j["species"]
        except (requests.RequestException, ValueError) as e:
            log.warning("GBIF: %s (%s)", name, e)
        out[name] = accepted
    return out


def decide(query: str, length: int, hits: Sequence[Hit], same_species_identity: float = 98.0, tie: float = 0.5) -> Identification:
    """The species of one query from its hits (see the module docs)."""
    r = Identification(query, length, list(hits))
    if not hits:
        return r
    best: dict[str, dict] = {}
    for h in hits:
        b = best.setdefault(h.species, {"identity": 0.0, "sources": set(), "n": 0})
        b["identity"] = max(b["identity"], h.identity)
        b["sources"].add(h.source)
        b["n"] += 1
    ranked = sorted(best.items(), key=lambda kv: -kv[1]["identity"])
    top = ranked[0][1]["identity"]
    close = [kv for kv in ranked if top - kv[1]["identity"] <= tie]
    close.sort(key=lambda kv: (-len(kv[1]["sources"]), -kv[1]["n"], -kv[1]["identity"]))
    species, info = close[0]
    r.species, r.identity, r.sources = species, round(info["identity"], 2), sorted(info["sources"])
    r.alternatives = [k for k, _ in close[1:]]
    if top >= same_species_identity:
        # As the desktop app: the best-ranked species names the query; the
        # others within 0.5% are listed as alternatives.
        r.verdict = "named"
    else:
        r.verdict = f"below {same_species_identity:g}%"
    return r


@dataclass
class IdentifyResult:
    results: dict[str, Identification]
    step: Step
    failures: dict[str, str] = field(default_factory=dict)

    def names(self) -> dict[str, str]:
        """Query → species for the queries named (verdict ``named``)."""
        return {q: r.species for q, r in self.results.items() if r.verdict == "named"}


def identify(sequences: SequencesLike, *, sources: Iterable[str] = ("genbank", "bold"), same_species_identity: float = 98.0,
             blast_options: dict | None = None, bold_options: dict | None = None, min_length: int = 100) -> IdentifyResult:
    """Identifies each sequence by BLAST (``"genbank"``) and the BOLD ID
    engine (``"bold"``); a failure of one source keeps the other.

    Parameters
    ----------
    sequences:
        A FASTA path, ``{name: sequence}``, pairs or SeqRecords.
    sources:
        ``"genbank"`` and/or ``"bold"``.
    same_species_identity:
        Identity (%) from which the best hit names the query.
    blast_options, bold_options:
        Keyword arguments of :func:`blast` and :func:`bold_id`.
    min_length:
        Shorter sequences (bases) are not sent.
    """
    seqs = {k: ungap(v) for k, v in read_sequences(sequences).items() if len(ungap(v)) >= min_length}
    hits: dict[str, list[Hit]] = {k: [] for k in seqs}
    failures = {}
    sources = list(sources)
    for src, fn, opts in (("genbank", blast, blast_options), ("bold", bold_id, bold_options)):
        if src not in sources:
            continue
        try:
            for q, hs in fn(seqs, **(opts or {})).items():
                hits.setdefault(q, []).extend(hs)
        except Exception as exc:  # one source may be down
            failures[src] = str(exc)
            log.warning("%s identification failed: %s", "GenBank BLAST" if src == "genbank" else "BOLD", exc)
    results = {q: decide(q, len(seqs[q]), hits.get(q, []), same_species_identity) for q in seqs}
    named = sum(r.verdict == "named" for r in results.values())
    answered = [src for src in sources if src not in failures]
    step = Step("identify", "BLAST + BOLD ID", None,
                params={"sources": answered, "asked": sources, "same_species_identity": same_species_identity,
                        "blast": {"database": "core_nt", "program": "megablast", **(blast_options or {})},
                        "bold": {"database": "public.tax-derep", **(bold_options or {})}},
                facts={"queries": len(seqs), "named": named, "species": len({r.species for r in results.values() if r.verdict == "named"}),
                       "failures": failures})
    return IdentifyResult(results, step, failures)


def identification_table(result: IdentifyResult, path: str) -> str:
    """The identifications as a TSV: query, species, identity, sources,
    verdict, alternatives and the best hit of each source."""
    with open(path, "w", encoding="utf-8", newline="") as handle:
        w = csv.writer(handle, delimiter="\t")
        w.writerow(["query", "length", "species", "identity", "sources", "verdict", "alternatives", "best_genbank", "best_bold"])
        for q, r in result.results.items():
            def best(src: str) -> str:
                hs = sorted((h for h in r.hits if h.source == src), key=lambda h: -h.identity)
                return f"{hs[0].species} {hs[0].identity:.2f}% {hs[0].accession}" if hs else ""
            w.writerow([q, r.length, r.species, "" if r.identity is None else f"{r.identity:.2f}", "+".join(r.sources),
                        r.verdict, "; ".join(r.alternatives), best("genbank"), best("bold")])
    return path
