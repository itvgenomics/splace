"""The methods text of a run, ready to paste into a paper, as the desktop
app writes it ("How to cite"): one paragraph per stage, in academic
language, with the programs, their versions and parameters and the works
cited, in English, Portuguese or Spanish.

    >>> from splace.methods import methods_text
    >>> text = methods_text([aln.step, trim.step, sat.step, ml.step, mptp_result.step], lang="pt")
    >>> print(text)

``splace methods splace_run.json`` writes it for a finished run.
"""
from __future__ import annotations

import json
from typing import Iterable

from . import __version__
from .steps import Step

REFERENCES = {
    "SPLACE": "Oliveira RRM, Vasconcelos S, Oliveira G (2022) SPLACE: A tool to automatically SPLit, Align, and ConcatenatE genes for phylogenomic inference of several organisms. Frontiers in Bioinformatics 2:1074802. https://doi.org/10.3389/fbinf.2022.1074802",
    "BOLD": "Ratnasingham S, Hebert PDN (2007) BOLD: The Barcode of Life Data System (http://www.barcodinglife.org). Molecular Ecology Notes 7(3):355–364. https://doi.org/10.1111/j.1471-8286.2007.01678.x",
    "BLAST": "Camacho C, Coulouris G, Avagyan V, Ma N, Papadopoulos J, Bealer K, Madden TL (2009) BLAST+: architecture and applications. BMC Bioinformatics 10:421. https://doi.org/10.1186/1471-2105-10-421",
    "MAFFT": "Katoh K, Standley DM (2013) MAFFT multiple sequence alignment software version 7: improvements in performance and usability. Molecular Biology and Evolution 30(4):772–780. https://doi.org/10.1093/molbev/mst010",
    "trimAl": "Capella-Gutiérrez S, Silla-Martínez JM, Gabaldón T (2009) trimAl: a tool for automated alignment trimming in large-scale phylogenetic analyses. Bioinformatics 25(15):1972–1973. https://doi.org/10.1093/bioinformatics/btp348",
    "ClipKIT": "Steenwyk JL, Buida TJ, Li Y, Shen XX, Rokas A (2020) ClipKIT: a multiple sequence alignment trimming software for accurate phylogenomic inference. PLOS Biology 18(12):e3001007. https://doi.org/10.1371/journal.pbio.3001007",
    "PhyKIT": "Steenwyk JL, Buida TJ, Labella AL, Li Y, Shen XX, Rokas A (2021) PhyKIT: a broadly applicable UNIX shell toolkit for processing and analyzing phylogenomic data. Bioinformatics 37(16):2325–2331. https://doi.org/10.1093/bioinformatics/btab096",
    "Philippe 2011": "Philippe H, Brinkmann H, Lavrov DV, Littlewood DTJ, Manuel M, Wörheide G, Baurain D (2011) Resolving difficult phylogenetic questions: why more sequences are not enough. PLOS Biology 9(3):e1000602. https://doi.org/10.1371/journal.pbio.1000602",
    "IQ-TREE": "Wong TKF, Ly-Trong N, Ren H, Demotte P, Baños H, Roger AJ, Susko E, Bielow C, De Maio N, Goldman N, Hahn MW, dos Reis M, Vinh LS, Huttley G, Lanfear R, Minh BQ (2026) IQ-TREE 3: phylogenomic inference software using complex evolutionary models. Molecular Biology and Evolution 43(5):msag117. https://doi.org/10.1093/molbev/msag117",
    "ModelFinder": "Kalyaanamoorthy S, Minh BQ, Wong TKF, von Haeseler A, Jermiin LS (2017) ModelFinder: fast model selection for accurate phylogenetic estimates. Nature Methods 14(6):587–589. https://doi.org/10.1038/nmeth.4285",
    "UFBoot2": "Hoang DT, Chernomor O, von Haeseler A, Minh BQ, Vinh LS (2018) UFBoot2: improving the ultrafast bootstrap approximation. Molecular Biology and Evolution 35(2):518–522. https://doi.org/10.1093/molbev/msx281",
    "SH-aLRT": "Guindon S, Dufayard JF, Lefort V, Anisimova M, Hordijk W, Gascuel O (2010) New algorithms and methods to estimate maximum-likelihood phylogenies: assessing the performance of PhyML 3.0. Systematic Biology 59(3):307–321. https://doi.org/10.1093/sysbio/syq010",
    "MrBayes": "Ronquist F, Teslenko M, van der Mark P, Ayres DL, Darling A, Höhna S, Larget B, Liu L, Suchard MA, Huelsenbeck JP (2012) MrBayes 3.2: efficient Bayesian phylogenetic inference and model choice across a large model space. Systematic Biology 61(3):539–542. https://doi.org/10.1093/sysbio/sys029",
    "mPTP": "Kapli P, Lutteropp S, Zhang J, Kobert K, Pavlidis P, Stamatakis A, Flouri T (2017) Multi-rate Poisson tree processes for single-locus species delimitation under maximum likelihood and Markov chain Monte Carlo. Bioinformatics 33(11):1630–1638. https://doi.org/10.1093/bioinformatics/btx025",
    "PTP": "Zhang J, Kapli P, Pavlidis P, Stamatakis A (2013) A general species delimitation method with applications to phylogenetic placements. Bioinformatics 29(22):2869–2876. https://doi.org/10.1093/bioinformatics/btt499",
    "GMYC": "Pons J, Barraclough TG, Gomez-Zurita J, Cardoso A, Duran DP, Hazell S, Kamoun S, Sumlin WD, Vogler AP (2006) Sequence-based species delimitation for the DNA taxonomy of undescribed insects. Systematic Biology 55(4):595–609. https://doi.org/10.1080/10635150600852011",
    "LSD2": "To TH, Jung M, Lycett S, Gascuel O (2016) Fast dating using least-squares criteria and algorithms. Systematic Biology 65(1):82–97. https://doi.org/10.1093/sysbio/syv068",
    "ASAP": "Puillandre N, Brouillet S, Achaz G (2021) ASAP: assemble species by automatic partitioning. Molecular Ecology Resources 21(2):609–620. https://doi.org/10.1111/1755-0998.13281",
    "ABGD": "Puillandre N, Lambert A, Brouillet S, Achaz G (2012) ABGD, Automatic Barcode Gap Discovery for primary species delimitation. Molecular Ecology 21(8):1864–1877. https://doi.org/10.1111/j.1365-294X.2011.05239.x",
    "PAML": "Yang Z (2007) PAML 4: Phylogenetic Analysis by Maximum Likelihood. Molecular Biology and Evolution 24(8):1586–1591. https://doi.org/10.1093/molbev/msm088",
    "Approximate likelihood": "dos Reis M, Yang Z (2011) Approximate likelihood calculation on a phylogeny for Bayesian estimation of divergence times. Molecular Biology and Evolution 28(7):2161–2172. https://doi.org/10.1093/molbev/msr045",
    "Relaxed clocks": "Rannala B, Yang Z (2007) Inferring speciation times under an episodic molecular clock. Systematic Biology 56(3):453–466. https://doi.org/10.1080/10635150701420643",
    "r8s": "Sanderson MJ (2003) r8s: inferring absolute rates of molecular evolution and divergence times in the absence of a molecular clock. Bioinformatics 19(2):301–302. https://doi.org/10.1093/bioinformatics/19.2.301",
    "Penalized likelihood": "Sanderson MJ (2002) Estimating absolute rates of molecular evolution and divergence times: a penalized likelihood approach. Molecular Biology and Evolution 19(1):101–109. https://doi.org/10.1093/oxfordjournals.molbev.a003974",
    "Langley-Fitch": "Langley CH, Fitch WM (1974) An examination of the constancy of the rate of molecular evolution. Journal of Molecular Evolution 3(3):161–177. https://doi.org/10.1007/BF01797451",
}

GENETIC_CODES = {
    1: ("standard", "padrão", "estándar"), 2: ("vertebrate mitochondrial", "mitocondrial de vertebrados", "mitocondrial de vertebrados"),
    4: ("mold, protozoan and coelenterate mitochondrial", "mitocondrial de fungos, protozoários e celenterados", "mitocondrial de hongos, protozoos y celentéreos"),
    5: ("invertebrate mitochondrial", "mitocondrial de invertebrados", "mitocondrial de invertebrados"),
    9: ("echinoderm and flatworm mitochondrial", "mitocondrial de equinodermos e platelmintos", "mitocondrial de equinodermos y platelmintos"),
    11: ("bacterial, archaeal and plant plastid", "de bactérias, arqueias e plastídeos", "de bacterias, arqueas y plástidos"),
}


class _Writer:
    def __init__(self, lang: str):
        self.lang = lang if lang in ("en", "pt", "es") else "en"
        self.cited: list[str] = []

    def tr(self, en: str, pt: str, es: str) -> str:
        return {"en": en, "pt": pt, "es": es}[self.lang]

    def cite(self, *names: str) -> str:
        parts = []
        for n in names:
            if n not in self.cited:
                self.cited.append(n)
            ref = REFERENCES[n]
            authors, year = ref.split(" (")[0], ref.split(" (")[1].split(")")[0]
            names_ = [a.strip().rsplit(" ", 1)[0] for a in authors.split(",")]
            who = names_[0] if len(names_) == 1 else f"{names_[0]} & {names_[1]}" if len(names_) == 2 else f"{names_[0]} et al."
            parts.append(f"{who} {year}")
        return "(" + "; ".join(parts) + ")"

    def named(self, tool: str, version: str | None) -> str:
        return f"{tool} v{version}" if version else tool

    def join(self, items: list[str]) -> str:
        items = [i for i in items if i]
        if len(items) <= 1:
            return "".join(items)
        return ", ".join(items[:-1]) + " " + self.tr("and", "e", "y") + " " + items[-1]

    @staticmethod
    def num(v, nd: int = 2) -> str:
        return "" if v is None else f"{v:.{nd}f}"


def _paragraphs(steps: list[Step], w: _Writer) -> list[str]:
    out: list[str] = []
    by = {}
    for s in steps:
        by.setdefault(s.kind, []).append(s)
    tr, cite, named = w.tr, w.cite, w.named
    head = tr(f"Analyses were run with the Python package of SPLACE v{__version__} {cite('SPLACE')}.",
              f"As análises foram feitas com o pacote Python do SPLACE v{__version__} {cite('SPLACE')}.",
              f"Los análisis se realizaron con el paquete Python de SPLACE v{__version__} {cite('SPLACE')}.")

    # Data
    data = [head]
    for s in by.get("input", []):
        f = s.facts
        data.append(tr(f"The data comprised {f.get('sequences')} sequences of {f.get('marker', 'the marker')} provided as FASTA.",
                       f"Os dados foram {f.get('sequences')} sequências de {f.get('marker', 'o marcador')} fornecidas em FASTA.",
                       f"Los datos fueron {f.get('sequences')} secuencias de {f.get('marker', 'el marcador')} proporcionadas en FASTA."))
    for s in by.get("bold", []):
        f, p = s.facts, s.params
        data.append(tr(f"Public records of BOLD Systems {cite('BOLD')} were retrieved for {w.join(p.get('taxa', []))} ({', '.join(p.get('markers', [])) or 'all markers'}) through the BOLD v5 portal API: {f.get('records')} records of {f.get('species')} species.",
                       f"Registros públicos do BOLD Systems {cite('BOLD')} foram obtidos para {w.join(p.get('taxa', []))} ({', '.join(p.get('markers', [])) or 'todos os marcadores'}) pela API do portal BOLD v5: {f.get('records')} registros de {f.get('species')} espécies.",
                       f"Se obtuvieron registros públicos de BOLD Systems {cite('BOLD')} para {w.join(p.get('taxa', []))} ({', '.join(p.get('markers', [])) or 'todos los marcadores'}) mediante la API del portal BOLD v5: {f.get('records')} registros de {f.get('species')} especies."))
    for s in by.get("identify", []):
        f, p = s.facts, s.params
        src = []
        if "genbank" in p.get("sources", []):
            b = p.get("blast", {})
            src.append(tr(f"BLAST ({b.get('program', 'megablast')}) against the GenBank {b.get('database', 'core_nt')} database {cite('BLAST')}",
                          f"BLAST ({b.get('program', 'megablast')}) contra a base {b.get('database', 'core_nt')} do GenBank {cite('BLAST')}",
                          f"BLAST ({b.get('program', 'megablast')}) contra la base {b.get('database', 'core_nt')} de GenBank {cite('BLAST')}"))
        if "bold" in p.get("sources", []):
            src.append(tr(f"the BOLD ID engine v5 ({p.get('bold', {}).get('database', 'public.tax-derep')}) {cite('BOLD')}",
                          f"o BOLD ID engine v5 ({p.get('bold', {}).get('database', 'public.tax-derep')}) {cite('BOLD')}",
                          f"el BOLD ID engine v5 ({p.get('bold', {}).get('database', 'public.tax-derep')}) {cite('BOLD')}"))
        t = p.get("same_species_identity", 98)
        failed = [x for x in p.get("asked", []) if x not in p.get("sources", [])]
        data.append(tr(f"The identity of each sequence was checked with {w.join(src)}; a sequence was assigned to the species of its best hit when the identity reached {t:g}% (hits within 0.5% compared, preferring the species found by both sources), which named {f.get('named')} of {f.get('queries')} sequences ({f.get('species')} species).",
                       f"A identidade de cada sequência foi verificada com {w.join(src)}; a sequência recebeu a espécie do melhor resultado quando a identidade atingiu {t:g}% (resultados a até 0,5% comparados, preferindo a espécie encontrada pelas duas fontes), o que nomeou {f.get('named')} de {f.get('queries')} sequências ({f.get('species')} espécies).",
                       f"La identidad de cada secuencia se verificó con {w.join(src)}; la secuencia recibió la especie del mejor resultado cuando la identidad alcanzó {t:g}% (resultados a menos de 0,5% comparados, prefiriendo la especie hallada por ambas fuentes), lo que nombró {f.get('named')} de {f.get('queries')} secuencias ({f.get('species')} especies)."))
        if failed:
            names = w.join(["GenBank BLAST" if x == "genbank" else "BOLD ID" for x in failed])
            data.append(tr(f"{names} did not answer during the run, so the identifications rest on the other source only.",
                           f"O {names} não respondeu durante a execução, e as identificações se baseiam apenas na outra fonte.",
                           f"{names} no respondió durante la ejecución, y las identificaciones se basan solo en la otra fuente."))
    out.append(" ".join(data))

    # Alignment, trimming, saturation
    aln = []
    for s in by.get("codon_alignment", []):
        f, p = s.facts, s.params
        code = p.get("genetic_code", 1)
        cname = GENETIC_CODES.get(code, (str(code),) * 3)[("en", "pt", "es").index(w.lang)]
        aln.append(tr(f"The {f.get('marker')} sequences were aligned by codons: each was placed in the reading frame with the fewest stop codons under the {cname} genetic code (NCBI table {code}), translated, aligned as amino acids with {named('MAFFT', s.version)} {cite('MAFFT')} using the {p.get('strategy')} strategy and back-translated with trimAl -backtrans {cite('trimAl')}, giving {f.get('sequences')} sequences and {f.get('length')} sites"
                      + (f"; {f.get('excluded')} sequences with internal stop codons were excluded" if f.get("excluded") else "") + ".",
                      f"As sequências de {f.get('marker')} foram alinhadas por códons: cada uma foi posta no quadro de leitura com menos códons de parada sob o código genético {cname} (tabela {code} do NCBI), traduzida, alinhada como aminoácidos com o {named('MAFFT', s.version)} {cite('MAFFT')} com a estratégia {p.get('strategy')} e retrotraduzida com o trimAl -backtrans {cite('trimAl')}, resultando em {f.get('sequences')} sequências e {f.get('length')} sítios"
                      + (f"; {f.get('excluded')} sequências com códons de parada internos foram excluídas" if f.get("excluded") else "") + ".",
                      f"Las secuencias de {f.get('marker')} se alinearon por codones: cada una se colocó en el marco de lectura con menos codones de parada bajo el código genético {cname} (tabla {code} del NCBI), se tradujo, se alineó como aminoácidos con {named('MAFFT', s.version)} {cite('MAFFT')} con la estrategia {p.get('strategy')} y se retrotradujo con trimAl -backtrans {cite('trimAl')}, lo que dio {f.get('sequences')} secuencias y {f.get('length')} sitios"
                      + (f"; se excluyeron {f.get('excluded')} secuencias con codones de parada internos" if f.get("excluded") else "") + "."))
    for s in by.get("trimming", []):
        f, p = s.facts, s.params
        if s.tool == "trimAl" and "backtrans" in str(p.get("codon", "")):
            aln.append(tr(f"Poorly aligned regions were removed with {named('trimAl', s.version)} {cite('trimAl')} using {p.get('method')} on the amino-acid alignment and back-translated (-backtrans), so whole codons were kept or removed ({f.get('before')} → {f.get('after')} sites).",
                          f"Regiões mal alinhadas foram removidas com o {named('trimAl', s.version)} {cite('trimAl')} usando {p.get('method')} no alinhamento de aminoácidos e retrotraduzidas (-backtrans), mantendo ou removendo códons inteiros ({f.get('before')} → {f.get('after')} sítios).",
                          f"Las regiones mal alineadas se eliminaron con {named('trimAl', s.version)} {cite('trimAl')} usando {p.get('method')} en el alineamiento de aminoácidos y se retrotradujeron (-backtrans), conservando o eliminando codones enteros ({f.get('before')} → {f.get('after')} sitios)."))
        elif s.tool == "ClipKIT":
            aln.append(tr(f"Alignments were trimmed with {named('ClipKIT', s.version)} {cite('ClipKIT')} in the {p.get('mode')} mode with --codon ({f.get('before')} → {f.get('after')} sites).",
                          f"Os alinhamentos foram trimados com o {named('ClipKIT', s.version)} {cite('ClipKIT')} no modo {p.get('mode')} com --codon ({f.get('before')} → {f.get('after')} sítios).",
                          f"Los alineamientos se recortaron con {named('ClipKIT', s.version)} {cite('ClipKIT')} en el modo {p.get('mode')} con --codon ({f.get('before')} → {f.get('after')} sitios)."))
        else:
            aln.append(tr(f"Alignments were trimmed with {named('trimAl', s.version)} {cite('trimAl')} ({p.get('method')}; {f.get('before')} → {f.get('after')} sites).",
                          f"Os alinhamentos foram trimados com o {named('trimAl', s.version)} {cite('trimAl')} ({p.get('method')}; {f.get('before')} → {f.get('after')} sítios).",
                          f"Los alineamientos se recortaron con {named('trimAl', s.version)} {cite('trimAl')} ({p.get('method')}; {f.get('before')} → {f.get('after')} sitios)."))
    for s in by.get("saturation", []):
        f, p = s.facts, s.params
        sl, verdicts = f.get("slopes", {}), f.get("verdicts", {})
        lab = {"pos1": tr("1st", "1ª", "1ª"), "pos2": tr("2nd", "2ª", "2ª"), "pos3": tr("3rd", "3ª", "3ª"), "all": tr("all sites", "todos os sítios", "todos los sitios")}
        words = {"ok": tr("little or no saturation", "pouca ou nenhuma saturação", "poca o ninguna saturación"),
                 "moderate": tr("moderate saturation", "saturação moderada", "saturación moderada"),
                 "saturated": tr("substantial saturation", "saturação substancial", "saturación sustancial"),
                 "insufficient": tr("too little data to judge", "dados insuficientes para avaliar", "datos insuficientes para evaluar")}
        keys = ["pos1", "pos2", "pos3"] if f.get("coding") else ["all"]
        groups: dict[str, list[str]] = {}
        for k in keys:
            groups.setdefault(verdicts.get(k, "insufficient"), []).append(k)
        parts = []
        for v, ks in groups.items():
            names = w.join([lab[k] for k in ks])
            where = (tr(f"at the {names} positions", f"nas {names} posições", f"en las {names} posiciones") if len(ks) > 1
                     else tr(f"at the {names} position", f"na {names} posição", f"en la {names} posición"))
            slopes = "; ".join(f"{lab[k]} = {sl[k]:.3f}" for k in ks if v in ("moderate", "saturated") and sl.get(k) is not None)
            parts.append(f"{words[v]} {where}" + (f" ({tr('slope', 'inclinação', 'pendiente')} {slopes})" if slopes else ""))
        verdict_text = w.join(parts) if f.get("coding") else words[verdicts.get("all", "insufficient")]
        aln.append(tr(f"Substitution saturation of {f.get('marker')} was assessed {'for each codon position, the 1st + 2nd positions and all sites ' if f.get('coding') else ''}with the saturation function of {named('PhyKIT', s.version)} {cite('PhyKIT')}, which regresses the uncorrected p-distances between taxa on their patristic distances {cite('Philippe 2011')}; the gene tree was inferred in {named('IQ-TREE', p.get('iqtree'))} {cite('IQ-TREE')} under {p.get('model')} (fast search) and the branch lengths of each subset estimated on that topology. Slopes below 0.5 were taken as moderate and below 0.3 as substantial saturation. {f.get('marker')} showed {verdict_text}. All codon positions were retained.",
                      f"A saturação de substituições de {f.get('marker')} foi avaliada {'em cada posição do códon, nas 1ª + 2ª posições e em todos os sítios ' if f.get('coding') else ''}com a função de saturação do {named('PhyKIT', s.version)} {cite('PhyKIT')}, que faz a regressão das distâncias p não corrigidas entre táxons sobre as distâncias patrísticas {cite('Philippe 2011')}; a árvore do gene foi inferida no {named('IQ-TREE', p.get('iqtree'))} {cite('IQ-TREE')} sob {p.get('model')} (busca rápida) e os comprimentos de ramo de cada subconjunto estimados nessa topologia. Inclinações abaixo de 0,5 indicaram saturação moderada e abaixo de 0,3 saturação substancial. O {f.get('marker')} mostrou {verdict_text}. Todas as posições do códon foram mantidas.",
                      f"La saturación de sustituciones de {f.get('marker')} se evaluó {'en cada posición del codón, en las 1ª + 2ª posiciones y en todos los sitios ' if f.get('coding') else ''}con la función de saturación de {named('PhyKIT', s.version)} {cite('PhyKIT')}, que hace la regresión de las distancias p no corregidas entre taxones sobre las distancias patrísticas {cite('Philippe 2011')}; el árbol del gen se infirió en {named('IQ-TREE', p.get('iqtree'))} {cite('IQ-TREE')} bajo {p.get('model')} (búsqueda rápida) y las longitudes de rama de cada subconjunto se estimaron en esa topología. Pendientes por debajo de 0,5 indicaron saturación moderada y por debajo de 0,3 saturación sustancial. {f.get('marker')} mostró {verdict_text}. Todas las posiciones del codón se conservaron."))
    if aln:
        out.append(" ".join(aln))

    # Trees
    trees = []
    for s in by.get("ml_tree", []):
        f, p = s.facts, s.params
        part = p.get("partitions")
        trees.append(tr(f"The maximum-likelihood tree was inferred in {named('IQ-TREE', s.version)} {cite('IQ-TREE')} from {f.get('taxa')} sequences and {f.get('sites')} sites"
                        + (f", partitioned {'by codon position' if part == ['pos1', 'pos2', 'pos3'] else f'into {len(part)} partitions'}" if part else "")
                        + (f", with the {'partitioning scheme and ' if part else ''}model{'s' if part else ''} selected by ModelFinder {cite('ModelFinder')} by BIC" + (f" ({f.get('best_model')})" if f.get("best_model") and not part else "") if str(p.get("model", "")).startswith("MF") else f" under {p.get('model')}")
                        + (f"; branch support was estimated with {p.get('ufboot')} ultrafast bootstrap replicates {cite('UFBoot2')}" if p.get("ufboot") else "")
                        + (f" and {p.get('alrt')} SH-aLRT replicates {cite('SH-aLRT')}" if p.get("alrt") else "")
                        + (f"; the tree was rooted on {w.join(p.get('outgroup'))}" if p.get("outgroup") else "") + f" (seed {p.get('seed')}).",
                        f"A árvore de máxima verossimilhança foi inferida no {named('IQ-TREE', s.version)} {cite('IQ-TREE')} a partir de {f.get('taxa')} sequências e {f.get('sites')} sítios"
                        + (f", particionados {'por posição do códon' if part == ['pos1', 'pos2', 'pos3'] else f'em {len(part)} partições'}" if part else "")
                        + (f", com {'o esquema de partições e os modelos escolhidos' if part else 'o modelo escolhido'} pelo ModelFinder {cite('ModelFinder')} pelo BIC" + (f" ({f.get('best_model')})" if f.get("best_model") and not part else "") if str(p.get("model", "")).startswith("MF") else f" sob {p.get('model')}")
                        + (f"; o suporte dos ramos foi estimado com {p.get('ufboot')} réplicas de ultrafast bootstrap {cite('UFBoot2')}" if p.get("ufboot") else "")
                        + (f" e {p.get('alrt')} réplicas de SH-aLRT {cite('SH-aLRT')}" if p.get("alrt") else "")
                        + (f"; a árvore foi enraizada em {w.join(p.get('outgroup'))}" if p.get("outgroup") else "") + f" (semente {p.get('seed')}).",
                        f"El árbol de máxima verosimilitud se infirió en {named('IQ-TREE', s.version)} {cite('IQ-TREE')} a partir de {f.get('taxa')} secuencias y {f.get('sites')} sitios"
                        + (f", particionados {'por posición del codón' if part == ['pos1', 'pos2', 'pos3'] else f'en {len(part)} particiones'}" if part else "")
                        + (f", con {'el esquema de particiones y los modelos elegidos' if part else 'el modelo elegido'} por ModelFinder {cite('ModelFinder')} según el BIC" + (f" ({f.get('best_model')})" if f.get("best_model") and not part else "") if str(p.get("model", "")).startswith("MF") else f" bajo {p.get('model')}")
                        + (f"; el soporte de las ramas se estimó con {p.get('ufboot')} réplicas de ultrafast bootstrap {cite('UFBoot2')}" if p.get("ufboot") else "")
                        + (f" y {p.get('alrt')} réplicas de SH-aLRT {cite('SH-aLRT')}" if p.get("alrt") else "")
                        + (f"; el árbol se enraizó en {w.join(p.get('outgroup'))}" if p.get("outgroup") else "") + f" (semilla {p.get('seed')})."))
    for s in by.get("mrbayes", []):
        f, p = s.facts, s.params
        mf = p.get("model") == "modelfinder"
        conv = w.join([x for x in (
            f"ASDSF {f['asdsf']:.4f}" if f.get("asdsf") is not None else "",
            tr(f"maximum PSRF {f['max_psrf']:.3f}", f"PSRF máximo {f['max_psrf']:.3f}", f"PSRF máximo {f['max_psrf']:.3f}") if f.get("max_psrf") is not None else "",
            tr(f"minimum ESS {f['min_ess']:.0f}", f"ESS mínimo {f['min_ess']:.0f}", f"ESS mínimo {f['min_ess']:.0f}") if f.get("min_ess") is not None else "")])
        models = ", ".join(f"{k}: {v}" for k, v in (f.get("models") or {}).items())
        trees.append(tr(f"Bayesian inference was performed in {named('MrBayes', s.version)} {cite('MrBayes')}"
                        + (f" with the models selected by ModelFinder {cite('ModelFinder')} among those available in MrBayes (--mset mrbayes; {models})" if mf else f" under {p.get('model')}")
                        + f": {p.get('runs')} independent runs of {p.get('chains')} Metropolis-coupled chains, {p.get('generations')} generations sampled every {p.get('sample_freq')}, the first {p.get('burnin') * 100:.0f}% discarded as burn-in"
                        + (f"; convergence: {conv}" if conv else "") + ". The majority-rule consensus tree, with posterior probabilities, is presented.",
                        f"A inferência bayesiana foi feita no {named('MrBayes', s.version)} {cite('MrBayes')}"
                        + (f" com os modelos escolhidos pelo ModelFinder {cite('ModelFinder')} entre os disponíveis no MrBayes (--mset mrbayes; {models})" if mf else f" sob {p.get('model')}")
                        + f": {p.get('runs')} corridas independentes de {p.get('chains')} cadeias acopladas, {p.get('generations')} gerações amostradas a cada {p.get('sample_freq')}, os primeiros {p.get('burnin') * 100:.0f}% descartados como burn-in"
                        + (f"; convergência: {conv}" if conv else "") + ". É apresentada a árvore de consenso de maioria, com as probabilidades posteriores.",
                        f"La inferencia bayesiana se realizó en {named('MrBayes', s.version)} {cite('MrBayes')}"
                        + (f" con los modelos elegidos por ModelFinder {cite('ModelFinder')} entre los disponibles en MrBayes (--mset mrbayes; {models})" if mf else f" bajo {p.get('model')}")
                        + f": {p.get('runs')} corridas independientes de {p.get('chains')} cadenas acopladas, {p.get('generations')} generaciones muestreadas cada {p.get('sample_freq')}, el primer {p.get('burnin') * 100:.0f}% descartado como burn-in"
                        + (f"; convergencia: {conv}" if conv else "") + ". Se presenta el árbol de consenso de mayoría, con las probabilidades posteriores."))
    if trees:
        out.append(" ".join(trees))

    # Species delimitation
    dl = []
    ptp = by.get("mptp", []) + by.get("ptp", [])
    if ptp:
        p = ptp[0].params
        res = w.join([f"{s.facts.get('species')} " + tr("species with ", "espécies com o ", "especies con ") + ("mPTP" if s.kind == "mptp" else "PTP") for s in ptp])
        dl.append(tr(f"Species were delimited on the ML tree with {named('mPTP', ptp[0].version)} {cite('mPTP')} under the multi-rate (mPTP) and single-rate PTP {cite('PTP')} models, by maximum likelihood"
                     + (", rooted on the outgroup, which was then removed (--outgroup_crop)" if p.get("crop_outgroup") else "")
                     + (", ignoring branches shorter than the minimum length detected from the p-distances (--minbr_auto)" if p.get("minbr_auto") else "") + f": {res}.",
                     f"As espécies foram delimitadas na árvore de ML com o {named('mPTP', ptp[0].version)} {cite('mPTP')} sob os modelos de múltiplas taxas (mPTP) e de taxa única PTP {cite('PTP')}, por máxima verossimilhança"
                     + (", enraizada no grupo externo, depois retirado (--outgroup_crop)" if p.get("crop_outgroup") else "")
                     + (", ignorando ramos mais curtos que o comprimento mínimo detectado pelas distâncias p (--minbr_auto)" if p.get("minbr_auto") else "") + f": {res}.",
                     f"Las especies se delimitaron en el árbol de ML con {named('mPTP', ptp[0].version)} {cite('mPTP')} bajo los modelos de múltiples tasas (mPTP) y de tasa única PTP {cite('PTP')}, por máxima verosimilitud"
                     + (", enraizado en el grupo externo, luego retirado (--outgroup_crop)" if p.get("crop_outgroup") else "")
                     + (", ignorando las ramas más cortas que la longitud mínima detectada por las distancias p (--minbr_auto)" if p.get("minbr_auto") else "") + f": {res}."))
    for s in by.get("gmyc", []):
        f, p = s.facts, s.params
        dl.append(tr(f"The single-threshold GMYC model {cite('GMYC')}, as implemented in pGMYC {cite('PTP')}, delimited {f.get('species')} species on the ML tree made ultrametric with {named('LSD2', p.get('lsd2'))} {cite('LSD2')} (relative dates, root 0 and tips 1{', rooted on the outgroup, which was then removed' if p.get('rooted_on_outgroup') else ''}; likelihood-ratio test, p < {p.get('pvalue')}).",
                     f"O modelo GMYC de limiar único {cite('GMYC')}, como implementado no pGMYC {cite('PTP')}, delimitou {f.get('species')} espécies na árvore de ML tornada ultramétrica com o {named('LSD2', p.get('lsd2'))} {cite('LSD2')} (datas relativas, raiz 0 e terminais 1{', enraizada no grupo externo, depois retirado' if p.get('rooted_on_outgroup') else ''}; teste da razão de verossimilhança, p < {p.get('pvalue')}).",
                     f"El modelo GMYC de umbral único {cite('GMYC')}, implementado en pGMYC {cite('PTP')}, delimitó {f.get('species')} especies en el árbol de ML hecho ultramétrico con {named('LSD2', p.get('lsd2'))} {cite('LSD2')} (fechas relativas, raíz 0 y terminales 1{', enraizado en el grupo externo, luego retirado' if p.get('rooted_on_outgroup') else ''}; prueba de razón de verosimilitud, p < {p.get('pvalue')})."))
    dist = {"k2p": "Kimura 2-parameter (K2P)", "jc69": "Jukes-Cantor (JC69)", "tn93": "Tamura-Nei (TN93)", "p": "p"}
    for s in by.get("asap", []):
        dl.append(tr(f"From pairwise {dist[s.params.get('distance', 'k2p')]} distances, ASAP {cite('ASAP')} proposed {s.facts.get('species')} species (best ASAP score).",
                     f"A partir das distâncias par a par {dist[s.params.get('distance', 'k2p')]}, o ASAP {cite('ASAP')} propôs {s.facts.get('species')} espécies (melhor escore ASAP).",
                     f"A partir de las distancias por pares {dist[s.params.get('distance', 'k2p')]}, ASAP {cite('ASAP')} propuso {s.facts.get('species')} especies (mejor puntuación ASAP)."))
    for s in by.get("abgd", []):
        p, f = s.params, s.facts
        prior = f"{f['prior']:.3g}" if f.get("prior") else ""
        dl.append(tr(f"ABGD {cite('ABGD')} ({dist[p.get('distance', 'k2p')]} distances, priors {p.get('p_min')}–{p.get('p_max')}, relative gap width X = {p.get('slope')}) found {f.get('species')} groups (initial partition at P = {prior}).",
                     f"O ABGD {cite('ABGD')} (distâncias {dist[p.get('distance', 'k2p')]}, prioris {p.get('p_min')}–{p.get('p_max')}, largura relativa do intervalo X = {p.get('slope')}) encontrou {f.get('species')} grupos (partição inicial em P = {prior}).",
                     f"ABGD {cite('ABGD')} (distancias {dist[p.get('distance', 'k2p')]}, prioris {p.get('p_min')}–{p.get('p_max')}, ancho relativo del intervalo X = {p.get('slope')}) encontró {f.get('species')} grupos (partición inicial en P = {prior})."))
    if dl:
        out.append(" ".join(dl))

    # Dating
    dt = []

    def cal_text(cals) -> str:
        items = []
        for c in cals or []:
            tips = c.get("tips", [])
            node = tr(f"the MRCA of {tips[0]} and {tips[-1]}", f"o ancestral comum mais recente de {tips[0]} e {tips[-1]}", f"el ancestro común más reciente de {tips[0]} y {tips[-1]}")
            lo, hi = c.get("min_age"), c.get("max_age")
            if lo is not None and lo == hi:
                items.append(tr(f"{node} fixed at {lo:g} Ma", f"{node} fixado em {lo:g} Ma", f"{node} fijado en {lo:g} Ma"))
            elif lo is not None and hi is not None:
                items.append(tr(f"{node} between {lo:g} and {hi:g} Ma", f"{node} entre {lo:g} e {hi:g} Ma", f"{node} entre {lo:g} y {hi:g} Ma"))
            elif lo is not None:
                items.append(tr(f"{node} at least {lo:g} Ma", f"{node} com no mínimo {lo:g} Ma", f"{node} con al menos {lo:g} Ma"))
            else:
                items.append(tr(f"{node} at most {hi:g} Ma", f"{node} com no máximo {hi:g} Ma", f"{node} con como máximo {hi:g} Ma"))
        return w.join(items)

    for s in by.get("mcmctree", []):
        p, f = s.params, s.facts
        clock = {"strict": tr("a strict clock", "relógio estrito", "reloj estricto"),
                 "independent": tr(f"independent log-normal rates {cite('Relaxed clocks')}", f"taxas independentes log-normais {cite('Relaxed clocks')}", f"tasas independientes log-normales {cite('Relaxed clocks')}"),
                 "correlated": tr(f"autocorrelated rates {cite('Relaxed clocks')}", f"taxas autocorrelacionadas {cite('Relaxed clocks')}", f"tasas autocorrelacionadas {cite('Relaxed clocks')}")}[p.get("clock", "independent")]
        hpd = f.get("root_hpd")
        root = f"{f.get('root_age'):.2f} Ma (95% HPD {hpd[0]:.2f}–{hpd[1]:.2f})" if f.get("root_age") is not None and hpd else ""
        dt.append(tr(f"Divergence times were estimated with MCMCtree in {named('PAML', s.version)} {cite('PAML')} on the rooted topology under {clock} and the {p.get('model')}+Γ{p.get('ncat')} model"
                     + (f", using the approximate likelihood {cite('Approximate likelihood')} (gradient and Hessian computed by BASEML)" if p.get("approximate") else ", with the exact likelihood")
                     + f"; the calibrations, as soft bounds, were {cal_text(p.get('calibrations'))}"
                     + f"; node ages followed a birth–death–sampling prior and the rate a gamma prior with mean {p.get('rate_mean')} substitutions per site per {p.get('time_unit'):g} Myr; after {p.get('burnin')} iterations of burn-in, {p.get('samples')} samples were taken every {p.get('sample_freq')} iterations (seed {p.get('seed')})."
                     + (f" The root was dated to {root}." if root else ""),
                     f"Os tempos de divergência foram estimados com o MCMCtree do {named('PAML', s.version)} {cite('PAML')} na topologia enraizada sob {clock} e o modelo {p.get('model')}+Γ{p.get('ncat')}"
                     + (f", com a verossimilhança aproximada {cite('Approximate likelihood')} (gradiente e hessiana calculados pelo BASEML)" if p.get("approximate") else ", com a verossimilhança exata")
                     + f"; as calibrações, como limites suaves, foram {cal_text(p.get('calibrations'))}"
                     + f"; as idades dos nós seguiram uma priori de nascimento–morte–amostragem e a taxa uma priori gama com média {p.get('rate_mean')} substituições por sítio a cada {p.get('time_unit'):g} Ma; após {p.get('burnin')} iterações de burn-in, {p.get('samples')} amostras foram tomadas a cada {p.get('sample_freq')} iterações (semente {p.get('seed')})."
                     + (f" A raiz foi datada em {root}." if root else ""),
                     f"Los tiempos de divergencia se estimaron con MCMCtree de {named('PAML', s.version)} {cite('PAML')} en la topología enraizada bajo {clock} y el modelo {p.get('model')}+Γ{p.get('ncat')}"
                     + (f", con la verosimilitud aproximada {cite('Approximate likelihood')} (gradiente y hessiana calculados por BASEML)" if p.get("approximate") else ", con la verosimilitud exacta")
                     + f"; las calibraciones, como límites suaves, fueron {cal_text(p.get('calibrations'))}"
                     + f"; las edades de los nodos siguieron una priori de nacimiento–muerte–muestreo y la tasa una priori gamma con media {p.get('rate_mean')} sustituciones por sitio cada {p.get('time_unit'):g} Ma; tras {p.get('burnin')} iteraciones de burn-in, se tomaron {p.get('samples')} muestras cada {p.get('sample_freq')} iteraciones (semilla {p.get('seed')})."
                     + (f" La raíz se dató en {root}." if root else "")))
    for s in by.get("r8s", []):
        p, f = s.params, s.facts
        pl = p.get("method") == "pl"
        how = (tr(f"penalized likelihood {cite('Penalized likelihood')} (truncated Newton; smoothing {p.get('smoothing'):g}{', chosen by cross-validation' if p.get('cross_validate') and f.get('cv_ok') else ''})",
                  f"verossimilhança penalizada {cite('Penalized likelihood')} (truncated Newton; suavização {p.get('smoothing'):g}{', escolhida por validação cruzada' if p.get('cross_validate') and f.get('cv_ok') else ''})",
                  f"verosimilitud penalizada {cite('Penalized likelihood')} (truncated Newton; suavizado {p.get('smoothing'):g}{', elegido por validación cruzada' if p.get('cross_validate') and f.get('cv_ok') else ''})")
               if pl else tr(f"a strict clock (Langley–Fitch) {cite('Langley-Fitch')}", f"relógio estrito (Langley–Fitch) {cite('Langley-Fitch')}", f"reloj estricto (Langley–Fitch) {cite('Langley-Fitch')}"))
        dt.append(tr(f"Divergence times were {'also ' if by.get('mcmctree') else ''}estimated with {named('r8s', s.version)} {cite('r8s')} by {how} on the branch lengths of the ML tree ({p.get('nsites')} sites), with {cal_text(p.get('calibrations'))}; the root was dated to {f.get('root_age'):.2f} Ma.",
                     f"Os tempos de divergência {'também ' if by.get('mcmctree') else ''}foram estimados com o {named('r8s', s.version)} {cite('r8s')} por {how} nos comprimentos de ramo da árvore de ML ({p.get('nsites')} sítios), com {cal_text(p.get('calibrations'))}; a raiz foi datada em {f.get('root_age'):.2f} Ma.",
                     f"Los tiempos de divergencia {'también ' if by.get('mcmctree') else ''}se estimaron con {named('r8s', s.version)} {cite('r8s')} por {how} en las longitudes de rama del árbol de ML ({p.get('nsites')} sitios), con {cal_text(p.get('calibrations'))}; la raíz se dató en {f.get('root_age'):.2f} Ma."))
    if dt:
        out.append(" ".join(dt))
    return out


def _pt_recommendation(text: str, lang: str) -> str:
    """The saturation recommendation in the language of the text."""
    table = {
        "the 3rd codon position is saturated; it can be excluded or analysed as its own partition":
            ("a 3ª posição do códon está saturada; pode ser excluída ou analisada como partição própria",
             "la 3ª posición del codón está saturada; puede excluirse o analizarse como partición propia"),
        "every codon position is saturated; analyse the gene as amino acids":
            ("todas as posições do códon estão saturadas; o gene deve ser analisado como aminoácidos",
             "todas las posiciones del codón están saturadas; el gen debe analizarse como aminoácidos"),
        "no position is saturated enough to be excluded; all positions were retained":
            ("nenhuma posição está saturada a ponto de ser excluída; todas foram mantidas",
             "ninguna posición está saturada como para excluirse; todas se conservaron"),
    }
    if lang == "en" or text not in table:
        return text
    return table[text][0 if lang == "pt" else 1]


def methods_text(steps: Iterable[Step | dict], lang: str = "en", references: bool = True) -> str:
    """The methods paragraphs of ``steps`` (the ``step`` of each result, or
    their dicts from ``splace_run.json``) and, with ``references``, the
    works cited."""
    items = [s if isinstance(s, Step) else Step.from_dict(s) for s in steps]
    w = _Writer(lang)
    paragraphs = _paragraphs(items, w)
    text = "\n\n".join(paragraphs)
    if references and w.cited:
        title = w.tr("References", "Referências", "Referencias")
        text += f"\n\n{title}\n\n" + "\n".join(REFERENCES[n] for n in sorted(w.cited, key=lambda n: REFERENCES[n]))
    return text


def methods_from_run(path: str, lang: str = "en") -> str:
    """The methods text of a ``splace_run.json`` written by a run."""
    with open(path, encoding="utf-8") as handle:
        data = json.load(handle)
    return methods_text(data.get("steps", []), lang)
