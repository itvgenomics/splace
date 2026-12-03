"""SPLACE: split, align and concatenate organelle genes into phylogenies, as
a command (``splace``) or a library other tools import.

The whole genome pipeline (GenBank/FASTA → genes → MAFFT → trimAl → IQ-TREE):

    from splace import SplaceConfig, run
    result = run(SplaceConfig(input_dir="genomes/", align=True, trim=True, tree=True))

Each analysis as a function that takes the data as parameters (FASTA paths,
``{name: sequence}`` dicts, Newick strings or files):

    from splace import (fetch_bold, identify, codon_align, trim_alignment,
                        saturation_test, ml_tree, mrbayes, mptp, gmyc, asap, abgd,
                        mcmctree, r8s, Calibration, barcode, methods_text)

Every result carries a ``step`` (program, version, parameters) and
:func:`methods_text` writes the methods paragraph of a list of steps, as the
desktop app does.
"""

# The one place the version is written: setup.py, the conda recipe and
# splace.py read it, and the GUI tests check that GUI/pubspec.yaml agrees.
__version__ = "4.2.2"

import importlib

# Names → module: loaded on first use, so `import splace.codon` does not
# need SynGenes (only the genome pipeline does).
_LAZY = {
    "SplaceConfig": "pipeline", "SplaceError": "pipeline", "SplaceResult": "pipeline", "run": "pipeline", "run_async": "pipeline",
    "align_multiple_files": "alignment.run_mafft_alignment",
    "build_ncbi_search_term": "ncbi_download", "download_genbank_records_from_search": "ncbi_download",
    "fetch_ncbi_summaries": "ncbi_download", "find_api_settings": "ncbi_download", "search_ncbi_genome_ids": "ncbi_download",
    "extract_multiple_genbanks": "read_genbank.genbank_handler", "extract_multiple_fastas": "read_fasta.fasta_handler",
    "trim_multiple_files": "trimming.run_trimal", "run_phylogeny_pipeline": "phylogeny.run_iqtree",
    # Analyses as functions
    "read_sequences": "sequences", "write_fasta": "sequences",
    "fetch_bold": "bold", "bold_to_fasta": "bold",
    "identify": "identify", "blast": "identify", "bold_id": "identify",
    "codon_align": "codon", "trim_alignment": "codon", "find_frame": "codon",
    "saturation_test": "saturation",
    "ml_tree": "phylo", "mrbayes": "phylo",
    "mptp": "delimitation", "gmyc": "delimitation", "asap": "delimitation", "abgd": "delimitation",
    "Calibration": "dating", "mcmctree": "dating", "r8s": "dating",
    "barcode": "barcoding",
    "methods_text": "methods",
    "find_tool": "tools", "tool_version": "tools", "tools_report": "tools",
    "Step": "steps",
}

__all__ = sorted(_LAZY) + ["__version__"]


def __getattr__(name: str):
    module = _LAZY.get(name)
    if module is None:
        raise AttributeError(f"module 'splace' has no attribute {name!r}")
    value = getattr(importlib.import_module(f".{module}", __name__), name)
    globals()[name] = value
    return value


def __dir__():
    return __all__
