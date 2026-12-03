"""The `splace` command (also `python -m splace` and `python splace.py`):
the options of a run, given as flags or as a YAML file (--run-config),
handed to splace.pipeline.run. Exit codes: 0 done, 1 the run could not go
on (the reason is logged), 130 interrupted."""
from __future__ import annotations

import argparse
import logging
import sys

import yaml

from . import __version__
from .pipeline import SplaceConfig, SplaceError, run

BANNER = f"""
{'#' * 70}

SPLACE {__version__} · GPL-3.0 · https://github.com/itvgenomics/splace
Renato Oliveira and Luan Rabelo

{'#' * 70}
"""


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="splace",
        usage='%(prog)s [options]',
        #description=pipenote_ascii_art,
        epilog="Other commands (each analysis on its own and DNA barcoding): splace {tools,bold,identify,align,saturation,tree,"
               "mrbayes,delimit,date,barcode,methods} -h.  Library use: from splace import SplaceConfig, run, barcode, mrbayes, mcmctree… (see the README).",
        formatter_class=argparse.RawDescriptionHelpFormatter,
        add_help=True,
        )
    parser.add_argument("--version", action="version", version=f"%(prog)s {__version__}")

    input_group = parser.add_argument_group(
        title="Input Files",
        description="Specify the directory that contains the sequence files to be processed."
    )
    input_group.add_argument(
        "-i", "--input_dir",
        required=False,
        type=str,
        help="Directory with FASTA (.fasta, .fa, .fas) or GenBank (.gb, .gbk) files. Optional when --ncbi-search-term is used.",
        default=None
    )

    output_group = parser.add_argument_group(
        title="Output Directory",
        description="Specify the directory where output files will be saved."
    )
    output_group.add_argument(
        "-o", "--output_dir",
        required=False,
        type=str,
        help="Directory to save output files. Default: 'splace_output/'.",
        default="splace_output/"
    )

    threads = parser.add_argument_group(
        title="Threads",
        description="Number of threads to use."
        )
    threads.add_argument(
        "-t", "--threads",
        default=8,
        type=int,
        help="Number of threads to use. Default is 8."
        )

    genbank_group = parser.add_argument_group(
        title="GenBank Options",
        description="Options for processing GenBank files."
    )
    genbank_group.add_argument(
        "--gb-type",
        choices=["mt", "cp"],
        help="Extract mitochondrial or chloroplast sequences from GenBank files.",
        default="mt"
    )
    genbank_group.add_argument(
        "--gbif",
        action="store_true",
        help="Query GBIF taxonomy for valid binomial species names found in GenBank records and store the retrieved ranks in the run metadata."
    )
    genbank_group.add_argument(
        "--fasta-header-config",
        type=str,
        default="fasta_header.yaml",
        help="Path to the YAML file that defines the FASTA header template. Default: 'fasta_header.yaml'."
    )

    remote_group = parser.add_argument_group(
        title="Remote Retrieval",
        description="Download GenBank genomes from NCBI using a taxonomic name/rank plus genome scope flags."
    )
    remote_group.add_argument(
        "--ncbi-search-term",
        type=str,
        default=None,
        help="Taxonomic name or rank used to build the NCBI genome query automatically (for example: 'Bufonidae' or 'Coffea')."
    )
    remote_group.add_argument(
        "--apis-env",
        type=str,
        default="apis.env",
        help="Path to an optional apis.env file containing NCBI_API_KEY and NCBI_EMAIL. Default: 'apis.env'."
    )
    remote_group.add_argument(
        "--ncbi-download-dir",
        type=str,
        default=None,
        help="Directory where GenBank files downloaded from NCBI will be saved."
    )
    remote_group.add_argument(
        "--ncbi-complete",
        action="store_true",
        help="Include complete genomes in the automatically generated NCBI query."
    )
    remote_group.add_argument(
        "--ncbi-partial",
        action="store_true",
        help="Include partial or incomplete genomes in the automatically generated NCBI query."
    )
    remote_group.add_argument(
        "--ncbi-refseq-only",
        action="store_true",
        help="Restrict the automatically generated NCBI query to RefSeq genomes only."
    )
    remote_group.add_argument(
        "--download-only",
        action="store_true",
        help="Run only the NCBI search/download stage and stop before marker extraction or downstream analyses."
    )

    gene_filter_group = parser.add_argument_group(
        title="Gene Filtering",
        description="Filter sequences either by specific gene names or by GenBank feature types."
    )
    gene_filter_options = gene_filter_group.add_mutually_exclusive_group()
    gene_filter_options.add_argument(
        "--genes",
        type=str,
        default=None,
        help="Comma-separated list of gene names (e.g., '12S,16S,COI') or path to a text file with one gene per line. "
             "Mutually exclusive with --feature-types. If not specified, uses the default gene list for the selected --gb-type."
    )
    gene_filter_options.add_argument(
        "--feature-types",
        type=str,
        default=None,
        help="Comma-separated list of GenBank feature types to extract (e.g., 'CDS,rRNA,tRNA'). "
             "Mutually exclusive with --genes. Only applies to GenBank files. Default: 'CDS'."
    )

    pipeline_group = parser.add_argument_group(
        title="Pipeline Options",
        description="Options for controlling the analysis pipeline."
    )
    pipeline_group.add_argument(
        "--align",
        action="store_true",
        help="Perform multiple sequence alignment using MAFFT."
    )
    pipeline_group.add_argument(
        "--trimal",
        action="store_true",
        help="Perform alignment trimming using TrimAl. Requires --align."
    )
    pipeline_group.add_argument(
        "--iqtree",
        action="store_true",
        help="Perform phylogenetic analysis using IQ-TREE. Requires --trimal."
    )
    pipeline_group.add_argument(
        "--benchmark",
        action="store_true",
        help="Enable benchmarking of execution time."
    )
    pipeline_group.add_argument(
        "--allow-missing",
        action="store_true",
        help="Allow missing data in the supermatrix. Missing genes are filled with '?' characters. "
             "Without this flag, genes absent from any taxon are removed from all."
    )
    pipeline_group.add_argument(
        "--config",
        type=str,
        default=None,
        help="Path to a YAML configuration file for MAFFT, TrimAl, and IQ-TREE parameters. "
             "See tools_config.yaml for the default template."
    )
    pipeline_group.add_argument(
        "--overwrite",
        action="store_true",
        help="Overwrite existing output directories if they already exist."
    )

    parser.add_argument(
        "--run-config",
        type=str,
        default=None,
        help="YAML file with the options of the whole run (same names as these options, e.g. input_dir, gb_type, "
             "align, trimal, iqtree); options given here on the command line take precedence.",
    )
    parser.add_argument("--quiet", action="store_true", help="Do not print the banner.")
    return parser


def config_from_args(parser: argparse.ArgumentParser, args: argparse.Namespace) -> SplaceConfig:
    """Defaults, then the --run-config file, then the options typed."""
    given = {k: v for k, v in vars(args).items() if k not in ("run_config", "quiet")}
    explicit = {k: v for k, v in given.items() if v != parser.get_default(k)}
    from_file = {}
    if args.run_config:
        with open(args.run_config, encoding="utf-8") as handle:
            from_file = yaml.safe_load(handle) or {}
        if not isinstance(from_file, dict):
            raise SplaceError(f"{args.run_config}: a run configuration must be a YAML mapping.")
        # File keys in the command-line spelling (gb-type) or the field one.
        from_file = {str(k).replace("-", "_"): v for k, v in from_file.items()}
    return SplaceConfig.from_dict({**given, **from_file, **explicit})


def main(argv: list[str] | None = None) -> int:
    argv = sys.argv[1:] if argv is None else list(argv)
    # Subcommands (each analysis on its own, the barcoding workflow, the
    # methods text); `splace genomes …` is the genome pipeline below.
    from .commands import COMMANDS, main as subcommand
    if argv and argv[0] in COMMANDS:
        return subcommand(argv)
    if argv and argv[0] == "genomes":
        argv = argv[1:]
    parser = build_parser()
    args = parser.parse_args(argv)
    logging.basicConfig(level=logging.INFO, format="%(asctime)s - %(levelname)s - %(message)s", datefmt="%Y/%m/%d - %H:%M:%S")
    if not args.quiet:
        print(BANNER)
    try:
        run(config_from_args(parser, args))
    except SplaceError as exc:
        logging.error(str(exc))
        return 1
    except KeyboardInterrupt:
        logging.error("Interrupted.")
        return 130
    return 0


if __name__ == "__main__":
    sys.exit(main())
