"""Public records of BOLD Systems (Ratnasingham & Hebert 2007) through the v5
portal API (``portal.boldsystems.org/api``), as the desktop app gets them.

    >>> from splace.bold import fetch_bold, bold_to_fasta
    >>> records = fetch_bold(["Selene"], markers=["COI-5P"])
    >>> bold_to_fasta(records, "selene_coi.fasta")

Taxon names of any rank are resolved by the portal's query preprocessor;
the records come as the portal's TSV, kept for the marker codes asked for
and with a sequence.
"""
from __future__ import annotations

import csv
import io
import logging
import re
import time
from dataclasses import asdict, dataclass
from typing import Iterable, Sequence

import requests

from .sequences import safe_name, write_fasta
from .steps import Step

log = logging.getLogger("splace")

BASE = "https://portal.boldsystems.org/api"
#: The API takes queries of at most 250 characters.
MAX_QUERY = 240
USER_AGENT = "SPLACE/4 (https://github.com/itvgenomics/splace)"


@dataclass
class BoldRecord:
    """One BOLD record (the columns of the portal TSV SPLACE uses)."""

    processid: str
    marker_code: str
    sequence: str
    sampleid: str = ""
    species: str = ""
    identification: str = ""
    genus: str = ""
    family: str = ""
    order: str = ""
    bin_uri: str = ""
    insdc_acs: str = ""
    country: str = ""
    lat: float | None = None
    lon: float | None = None
    institution: str = ""

    @property
    def name(self) -> str:
        """Species, or the identification when the record has no species."""
        return self.species or self.identification or self.genus


def _get(path: str, params: dict, session: requests.Session, retries=(2, 5, 10, 20)) -> str:
    """GET with retries on busy answers (429, 5xx): the portal turns away
    requests that come in quick succession."""
    for attempt in range(len(retries) + 1):
        r = session.get(f"{BASE}{path}", params=params, timeout=300, headers={"User-Agent": USER_AGENT})
        if r.status_code == 200:
            return r.text
        if (r.status_code == 429 or r.status_code >= 500) and attempt < len(retries):
            time.sleep(retries[attempt])
            continue
        raise requests.HTTPError(f"BOLD returned {r.status_code}: {r.text[:200]}")
    raise AssertionError


def query_batches(items: Sequence[str], limit: int = MAX_QUERY) -> list[str]:
    """``items`` joined by ``;`` in queries of at most ``limit`` characters."""
    out, cur = [], ""
    for it in items:
        if cur and len(cur) + 1 + len(it) > limit:
            out.append(cur)
            cur = ""
        cur = it if not cur else f"{cur};{it}"
    if cur:
        out.append(cur)
    return out


def taxon_terms(names: Iterable[str], session: requests.Session | None = None) -> list[str]:
    """The BOLD taxon terms (``tax:species:Selene vomer``,
    ``tax:genus:Selene``) of ``names``; names BOLD does not hold are left out."""
    s = session or requests.Session()
    clean = sorted({n.replace(";", " ").strip() for n in names if n.strip() and len(n) <= MAX_QUERY})
    terms: list[str] = []
    for batch in query_batches(clean):
        import json
        body = json.loads(_get("/query/preprocessor", {"query": batch}, s))
        for t in body.get("successful_terms", []) or []:
            for m in str(t.get("matched", "")).split(";"):
                if m.startswith("tax:") and m not in terms:
                    terms.append(m)
    return terms


def marker_counts(names: Iterable[str], session: requests.Session | None = None) -> dict[str, int]:
    """Records per BOLD marker code (``COI-5P``, ``rbcL``, ``matK``, ``ITS``…)
    of the taxa ``names``: what :func:`fetch_bold` would bring."""
    import json
    s = session or requests.Session()
    out: dict[str, int] = {}
    for batch in query_batches(taxon_terms(names, s)):
        body = json.loads(_get("/summary", {"query": batch, "fields": "marker_code", "reduce_operation": "count"}, s))
        for k, v in (body.get("marker_code") or {}).items():
            out[k] = out.get(k, 0) + int(v)
    return out


_NONE = re.compile(r"^(unrecoverable|unknown|not (specified|available|collected)|n/?a|none|null)$", re.I)


def _clean_sequence(seq: str) -> str:
    """BOLD sequences may carry gaps and lower case; ``-`` are removed and
    the ends trimmed of ``N``."""
    s = re.sub(r"[^A-Za-z]", "", seq or "").upper()
    return s.strip("N")


def parse_bold_tsv(tsv: str, markers: Iterable[str] = ()) -> list[BoldRecord]:
    """Rows of a portal TSV for ``markers`` (all when empty), with a sequence."""
    want = {m.lower() for m in markers}
    out = []
    for row in csv.DictReader(io.StringIO(tsv), delimiter="\t"):
        def v(k: str) -> str:
            x = (row.get(k) or "").strip()
            return "" if _NONE.match(x) else x
        coord = re.search(r"(-?\d+(?:\.\d+)?)\s*,\s*(-?\d+(?:\.\d+)?)", v("coord"))
        r = BoldRecord(
            processid=v("processid"), marker_code=v("marker_code"), sequence=_clean_sequence(v("nuc")),
            sampleid=v("sampleid"), species=v("species"), identification=v("identification"), genus=v("genus"),
            family=v("family"), order=v("order"), bin_uri=v("bin_uri"), insdc_acs=v("insdc_acs"),
            country=v("country/ocean"), lat=float(coord.group(1)) if coord else None,
            lon=float(coord.group(2)) if coord else None, institution=v("inst"),
        )
        if not r.sequence or not r.processid:
            continue
        if want and r.marker_code.lower() not in want:
            continue
        out.append(r)
    return out


@dataclass
class BoldResult:
    records: list[BoldRecord]
    terms: list[str]
    step: Step


def fetch_bold(
    taxa: Iterable[str] | str,
    markers: Sequence[str] = ("COI-5P",),
    *,
    max_records: int = 60000,
    exclude_genbank: bool = False,
    min_length: int = 0,
    session: requests.Session | None = None,
) -> BoldResult:
    """Downloads the public BOLD records of ``taxa`` (names of any rank) for
    the marker codes ``markers``.

    Parameters
    ----------
    taxa:
        Taxon names (``"Selene"``, ``"Carangidae"``, ``"Selene vomer"``).
    markers:
        BOLD marker codes kept (``COI-5P`` by default; ``rbcL``, ``matK``,
        ``ITS``…; empty keeps all).
    max_records:
        Refuse queries larger than this (a family can hold 100 000 records).
    exclude_genbank:
        Drop the records BOLD mirrors from GenBank (``insdc_acs`` filled),
        when GenBank is searched separately.
    min_length:
        Drop sequences shorter than this (bases).

    Returns a :class:`BoldResult` (records, the BOLD terms and the
    provenance ``step``).
    """
    import json
    names = [taxa] if isinstance(taxa, str) else list(taxa)
    s = session or requests.Session()
    terms = taxon_terms(names, s)
    if not terms:
        raise ValueError(f"BOLD knows none of: {', '.join(names)}")
    total = sum(marker_counts_for_terms(terms, s).values())
    if total > max_records:
        raise ValueError(f"BOLD has {total} records for {', '.join(names)}: more than max_records={max_records}; narrow the taxa.")
    found: dict[str, BoldRecord] = {}
    for batch in query_batches(terms):
        q = json.loads(_get("/query", {"query": batch, "extent": "full"}, s))
        qid = q.get("query_id")
        if not qid:
            raise requests.HTTPError(f"BOLD did not accept the query {batch}")
        tsv = _get(f"/documents/{qid}/download", {"format": "tsv"}, s)
        for r in parse_bold_tsv(tsv, markers):
            found[f"{r.processid}|{r.marker_code}"] = r
    records = [r for r in found.values()
               if len(r.sequence) >= min_length and not (exclude_genbank and r.insdc_acs)]
    log.info("BOLD: %d record(s) of %s (%s)", len(records), ", ".join(names), ", ".join(markers) or "all markers")
    step = Step("bold", "BOLD Systems", "v5 portal API",
                params={"taxa": names, "markers": list(markers), "exclude_genbank": exclude_genbank, "min_length": min_length},
                facts={"records": len(records), "species": len({r.name for r in records if r.name}), "terms": terms})
    return BoldResult(records, terms, step)


def marker_counts_for_terms(terms: Sequence[str], session: requests.Session) -> dict[str, int]:
    import json
    out: dict[str, int] = {}
    for batch in query_batches(terms):
        body = json.loads(_get("/summary", {"query": batch, "fields": "marker_code", "reduce_operation": "count"}, session))
        for k, v in (body.get("marker_code") or {}).items():
            out[k] = out.get(k, 0) + int(v)
    return out


def bold_to_fasta(records: Sequence[BoldRecord], path: str, header: str = "{processid}_{species}") -> str:
    """Writes the records as FASTA; ``header`` takes the fields of
    :class:`BoldRecord` (``{processid}``, ``{species}``, ``{bin_uri}``,
    ``{sampleid}``, ``{marker_code}``…), made safe for every program."""
    seqs = {}
    for r in records:
        d = asdict(r)
        d["species"] = r.name
        name = safe_name(header.format(**d))
        while name in seqs:
            name += "_"
        seqs[name] = r.sequence
    return write_fasta(seqs, path)


def bold_table(records: Sequence[BoldRecord], path: str) -> str:
    """The records as a TSV (one row each, the fields of :class:`BoldRecord`
    but the sequence)."""
    cols = [k for k in BoldRecord.__dataclass_fields__ if k != "sequence"]
    with open(path, "w", encoding="utf-8", newline="") as handle:
        w = csv.writer(handle, delimiter="\t")
        w.writerow(cols)
        for r in records:
            w.writerow([getattr(r, c) if getattr(r, c) is not None else "" for c in cols])
    return path
