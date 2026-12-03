"""SPLACE as a library: the pipeline that the `splace` command runs, as one
call that other tools can embed (Python scripts, Snakemake, Nextflow,
Galaxy wrappers…).

    from splace import SplaceConfig, run

    result = run(SplaceConfig(input_dir="genomes/", output_dir="out/", gb_type="mt",
                              align=True, trim=True, tree=True, threads=8))
    print(result.trimmed, result.phylogeny_dir)

A run can also be described in a YAML file (`SplaceConfig.from_yaml`), with
the same names as the command-line options. Problems (bad options, missing
programs or inputs) raise `SplaceError` instead of ending the process, and
every run writes `splace_run.json` in its output folder: the version, the
parameters and the files it produced, for the tool that called it.
"""
from __future__ import annotations

import asyncio
import json
import logging
import os
import re
import shutil
import time
from dataclasses import asdict, dataclass, field, fields
from pathlib import Path
from typing import Any, Mapping

import yaml

from . import __version__

log = logging.getLogger("splace")

DEFAULT_FASTA_HEADER_CONFIG = {
    "template": "{accession}_{family}_{genus}_{species}",
    "missing_value": "?",
}

# Parameters of the programs; a run's `tools` (or the --config YAML) is merged over them.
DEFAULT_TOOL_CONFIG = {
    "mafft": {"params": "--auto", "preserve_case": True, "timeout": 3600},
    "trimal": {"params": "-automated1", "timeout": 3600},
    "iqtree": {"bootstrap": 1000, "model": "MFP", "extra_args": ""},
}

# Folders a run writes; an existing one needs `overwrite`.
OUTPUT_FOLDERS = ("markers_fasta", "aligned_markers", "trimmed_markers", "phylogeny")


class SplaceError(Exception):
    """A run that cannot go on: bad options, missing programs or inputs, or a failed step."""


@dataclass
class SplaceConfig:
    """Every option of a run. The names follow the command-line options
    (`--input_dir` → `input_dir`); `trim` and `tree` are `--trimal` and
    `--iqtree`."""

    input_dir: str | None = None
    output_dir: str = "splace_output"
    threads: int = 8
    gb_type: str = "mt"
    gbif: bool = False
    # YAML with the FASTA header template; None uses the default template
    # (header_template / missing_value, when given, win over the file).
    fasta_header_config: str | None = None
    header_template: str | None = None
    missing_value: str | None = None
    ncbi_search_term: str | None = None
    ncbi_download_dir: str | None = None
    ncbi_complete: bool = False
    ncbi_partial: bool = False
    ncbi_refseq_only: bool = False
    apis_env: str = "apis.env"
    download_only: bool = False
    genes: list[str] | None = None
    feature_types: list[str] | None = None
    align: bool = False
    trim: bool = False
    tree: bool = False
    allow_missing: bool = False
    tools: dict[str, dict[str, Any]] = field(default_factory=dict)
    overwrite: bool = False
    benchmark: bool = False

    # Command-line names that differ from the field names.
    _ALIASES = {"trimal": "trim", "iqtree": "tree", "config": "tools", "input": "input_dir", "output": "output_dir"}

    @classmethod
    def from_dict(cls, values: Mapping[str, Any]) -> "SplaceConfig":
        """A config from a mapping with field or command-line names
        (`gb-type`, `trimal`, `iqtree`…). `genes` and `feature_types` may be
        comma-separated strings, and `genes` a file with one gene per line;
        `tools` (or `config`) may be a YAML file of program parameters."""
        known = {f.name for f in fields(cls)}
        out: dict[str, Any] = {}
        for raw_key, value in values.items():
            key = str(raw_key).replace("-", "_")
            key = cls._ALIASES.get(key, key)
            if key not in known:
                raise SplaceError(f"Unknown option '{raw_key}'. Known options: {', '.join(sorted(known))}.")
            out[key] = value
        for key in ("genes", "feature_types"):
            if isinstance(out.get(key), str):
                text = out[key]
                if key == "genes" and os.path.isfile(text):
                    with open(text, encoding="utf-8") as handle:
                        out[key] = [line.strip() for line in handle if line.strip()]
                else:
                    out[key] = [item.strip() for item in text.split(",") if item.strip()]
        if isinstance(out.get("tools"), (str, os.PathLike)):
            out["tools"] = load_tool_config(out["tools"])
        return cls(**out)

    @classmethod
    def from_yaml(cls, path: str | os.PathLike) -> "SplaceConfig":
        """A config from a YAML file with the same names as `from_dict`."""
        with open(path, encoding="utf-8") as handle:
            data = yaml.safe_load(handle) or {}
        if not isinstance(data, dict):
            raise SplaceError(f"{path}: a run configuration must be a YAML mapping.")
        return cls.from_dict(data)

    def to_dict(self) -> dict[str, Any]:
        return asdict(self)


@dataclass
class SplaceResult:
    """What a run produced (absolute paths)."""

    output_dir: str
    downloaded: list[str] = field(default_factory=list)
    genbank_files: list[str] = field(default_factory=list)
    fasta_files: list[str] = field(default_factory=list)
    markers: list[str] = field(default_factory=list)
    aligned: list[str] = field(default_factory=list)
    trimmed: list[str] = field(default_factory=list)
    phylogeny_dir: str | None = None
    summary_file: str | None = None
    seconds: float = 0.0


def load_tool_config(path: str | os.PathLike) -> dict[str, dict[str, Any]]:
    """Program parameters (mafft, trimal, iqtree sections) from a YAML file."""
    if not os.path.isfile(path):
        raise SplaceError(f"Config file '{path}' not found.")
    with open(path, encoding="utf-8") as handle:
        data = yaml.safe_load(handle) or {}
    return {k: v for k, v in data.items() if k in DEFAULT_TOOL_CONFIG and isinstance(v, dict)}


def tool_parameters(config: SplaceConfig) -> dict[str, dict[str, Any]]:
    """The defaults with the run's own parameters on top."""
    merged = {k: dict(v) for k, v in DEFAULT_TOOL_CONFIG.items()}
    for section, values in (config.tools or {}).items():
        if section in merged and isinstance(values, dict):
            merged[section].update(values)
    return merged


def ensure_default_fasta_header_config(config_path: str) -> None:
    """Writes the default header template to `config_path` when it does not exist."""
    if os.path.exists(config_path):
        return
    config_dir = os.path.dirname(config_path)
    if config_dir:
        os.makedirs(config_dir, exist_ok=True)
    with open(config_path, "w", encoding="utf-8") as handle:
        yaml.safe_dump(DEFAULT_FASTA_HEADER_CONFIG, handle, sort_keys=False)
    log.info(f"Created default FASTA header configuration at: {config_path}")


def load_fasta_header_config(config_path: str | None) -> tuple[str, str]:
    """The header template and the missing-value mark; None gives the defaults."""
    from .read_genbank.genbank_handler import FASTA_HEADER_FIELDS

    config = dict(DEFAULT_FASTA_HEADER_CONFIG)
    if config_path:
        ensure_default_fasta_header_config(config_path)
        with open(config_path, encoding="utf-8") as handle:
            raw_config = yaml.safe_load(handle) or {}
        if isinstance(raw_config, str):
            config["template"] = raw_config
        elif isinstance(raw_config, dict):
            config.update({key: value for key, value in raw_config.items() if value is not None})
        else:
            raise SplaceError("FASTA header configuration must be a YAML string or mapping.")
    template = str(config.get("template", "")).strip()
    missing_value = str(config.get("missing_value", "?") or "?")
    check_header_template(template, FASTA_HEADER_FIELDS)
    return template, missing_value


def check_header_template(template: str, available) -> None:
    placeholders = set(re.findall(r"\{([a-zA-Z_][a-zA-Z0-9_]*)\}", template))
    if not template:
        raise SplaceError("FASTA header template cannot be empty.")
    if not placeholders:
        raise SplaceError("FASTA header template must contain at least one placeholder like {accession}.")
    invalid = sorted(placeholders - set(available))
    if invalid:
        raise SplaceError(f"Unsupported FASTA header placeholders: {', '.join(invalid)}. "
                          f"Available fields: {', '.join(sorted(available))}.")


def collect_input_files(input_directories) -> tuple[list[str], list[str]]:
    """GenBank and FASTA files found (recursively) in the folders given."""
    genbank_files, fasta_files = set(), set()
    for input_dir in input_directories:
        if not input_dir:
            continue
        if not os.path.exists(input_dir):
            raise SplaceError(f"Input directory '{input_dir}' not found.")
        for root, _, files in os.walk(input_dir):
            for file_name in files:
                file_path = os.path.join(root, file_name)
                lowered = file_name.lower()
                if lowered.endswith((".gb", ".gbk", ".genbank")):
                    genbank_files.add(file_path)
                elif lowered.endswith((".fasta", ".fa", ".fas")):
                    fasta_files.add(file_path)
    return sorted(genbank_files), sorted(fasta_files)


def required_programs(config: SplaceConfig) -> list[tuple[str, list[str]]]:
    """External programs the steps asked for need (name, accepted executables)."""
    needed = []
    if config.align:
        needed.append(("MAFFT", ["mafft"]))
    if config.trim:
        needed.append(("trimAl", ["trimal"]))
    if config.tree:
        needed.append(("IQ-TREE", ["iqtree3", "iqtree2", "iqtree"]))
    return needed


def find_programs(config: SplaceConfig) -> dict[str, str]:
    """Paths of the programs the run needs; SplaceError names the missing ones."""
    found, missing = {}, []
    for name, exes in required_programs(config):
        path = next((shutil.which(exe) for exe in exes if shutil.which(exe)), None)
        if path:
            found[name] = path
        else:
            missing.append(name)
    if missing:
        raise SplaceError(
            f"Not found in PATH: {', '.join(missing)}. Install them (the conda package and environment.yml bring "
            "them all) or put them in PATH.")
    return found


def validate(config: SplaceConfig) -> None:
    """The checks of the command line, as exceptions."""
    if config.gb_type not in ("mt", "cp"):
        raise SplaceError("gb_type must be 'mt' (mitochondrion) or 'cp' (chloroplast).")
    if config.genes and config.feature_types:
        raise SplaceError("Use genes or feature_types, not both.")
    if not config.input_dir and not config.ncbi_search_term:
        raise SplaceError("Provide input_dir or ncbi_search_term.")
    if config.ncbi_search_term and not config.ncbi_download_dir:
        raise SplaceError("ncbi_search_term requires ncbi_download_dir.")
    if config.ncbi_download_dir and not config.ncbi_search_term:
        raise SplaceError("ncbi_download_dir requires ncbi_search_term.")
    if config.download_only and not config.ncbi_search_term:
        raise SplaceError("download_only requires ncbi_search_term.")
    if config.ncbi_search_term and not (config.ncbi_complete or config.ncbi_partial):
        raise SplaceError("ncbi_search_term requires ncbi_complete or ncbi_partial (or both).")
    if config.trim and not config.align:
        raise SplaceError("trim (--trimal) requires align (--align).")
    if config.tree and not config.trim:
        raise SplaceError("tree (--iqtree) requires trim (--trimal).")
    if config.threads < 1:
        raise SplaceError("threads must be 1 or more.")


def run(config: SplaceConfig | Mapping[str, Any] | str | os.PathLike) -> SplaceResult:
    """Runs the pipeline (a config, a mapping or a YAML file) and returns what it made.

    Inside a running event loop (Jupyter, IPython) the pipeline runs in a
    thread of its own; there, ``await run_async(config)`` also works."""
    try:
        asyncio.get_running_loop()
    except RuntimeError:
        return asyncio.run(run_async(config))
    from concurrent.futures import ThreadPoolExecutor
    with ThreadPoolExecutor(1) as pool:
        return pool.submit(lambda: asyncio.run(run_async(config))).result()


async def run_async(config: SplaceConfig | Mapping[str, Any] | str | os.PathLike) -> SplaceResult:
    """`run` for callers that already have an event loop (notebooks, async apps)."""
    if isinstance(config, (str, os.PathLike)):
        config = SplaceConfig.from_yaml(config)
    elif isinstance(config, Mapping):
        config = SplaceConfig.from_dict(config)
    validate(config)
    programs = find_programs(config)
    started = time.time()
    tools = tool_parameters(config)
    out_dir = os.path.abspath(config.output_dir)
    os.makedirs(out_dir, exist_ok=True, mode=0o755)
    result = SplaceResult(output_dir=out_dir)

    from .utils import Benchmark

    benchmark = Benchmark(output_path=os.path.join(out_dir, "benchmark.tsv"), enabled=config.benchmark)

    input_directories = [config.input_dir] if config.input_dir else []
    if config.ncbi_search_term:
        from .ncbi_download import download_genbank_records_from_search

        benchmark.start("NCBI Download")
        try:
            result.downloaded = list(await asyncio.to_thread(
                download_genbank_records_from_search,
                taxon_name=config.ncbi_search_term,
                output_dir=config.ncbi_download_dir,
                data_type=config.gb_type,
                include_complete=config.ncbi_complete,
                include_partial=config.ncbi_partial,
                refseq_only=config.ncbi_refseq_only,
                env_path=config.apis_env,
            ) or [])
        finally:
            benchmark.stop("NCBI Download")
        input_directories.append(config.ncbi_download_dir)
        log.info(f"Downloaded {len(result.downloaded)} GenBank file(s) from NCBI into '{config.ncbi_download_dir}'.")

    if config.download_only:
        benchmark.save(input_dir=config.ncbi_download_dir, file_count=len(result.downloaded))
        log.info("NCBI retrieval finished; run again with extraction, alignment, trimming or phylogeny.")
        return _finish(config, result, programs, started)

    genbank_files, fasta_files = collect_input_files(input_directories)
    result.genbank_files, result.fasta_files = genbank_files, fasta_files
    if not genbank_files and not fasta_files:
        raise SplaceError("No GenBank or FASTA files were found in the supplied input sources.")
    log.info(f"Found {len(fasta_files)} FASTA and {len(genbank_files)} GenBank file(s) in: {', '.join(input_directories)}")

    for sub in OUTPUT_FOLDERS:
        path = os.path.join(out_dir, sub)
        if os.path.exists(path):
            if not config.overwrite:
                raise SplaceError(f"Output directory '{path}' already exists. Use overwrite (--overwrite) to replace it.")
            shutil.rmtree(path)
            log.info(f"Removed existing directory: {path}")

    template, missing_value = load_fasta_header_config(config.fasta_header_config)
    if config.header_template:
        from .read_genbank.genbank_handler import FASTA_HEADER_FIELDS

        check_header_template(config.header_template, FASTA_HEADER_FIELDS)
        template = config.header_template
    if config.missing_value:
        missing_value = config.missing_value

    try:
        markers: set[str] = set()
        if genbank_files:
            from .read_genbank.genbank_handler import extract_multiple_genbanks

            benchmark.start("GenBank Extraction")
            markers.update(await extract_multiple_genbanks(
                genbank_files=genbank_files,
                output_dir=os.path.join(out_dir, "markers_fasta"),
                report_dir=out_dir,
                data_type=config.gb_type,
                max_concurrent=config.threads,
                genes_filter=config.genes,
                feature_types=config.feature_types,
                gbif_enabled=config.gbif,
                header_template=template,
                missing_value=missing_value,
            ) or [])
            benchmark.stop("GenBank Extraction")
        if fasta_files:
            from .read_fasta.fasta_handler import extract_multiple_fastas

            benchmark.start("FASTA Extraction")
            markers.update(await extract_multiple_fastas(
                fasta_files=fasta_files,
                output_dir=os.path.join(out_dir, "markers_fasta"),
                data_type=config.gb_type,
                max_concurrent=config.threads,
                genes_filter=config.genes,
            ) or [])
            benchmark.stop("FASTA Extraction")
        result.markers = sorted(markers)

        if result.markers and config.align:
            from .alignment.run_mafft_alignment import align_multiple_files

            log.info(f"Starting alignment for {len(result.markers)} files...")
            benchmark.start("Alignment")
            result.aligned = list(await align_multiple_files(
                fasta_files=result.markers,
                output_dir=os.path.join(out_dir, "aligned_markers"),
                threads=config.threads,
                mafft_params=tools["mafft"]["params"],
                preserve_case=tools["mafft"]["preserve_case"],
                timeout=tools["mafft"]["timeout"],
            ) or [])
            benchmark.stop("Alignment")

        if result.aligned and config.trim:
            from .trimming.run_trimal import trim_multiple_files

            log.info(f"Starting trimming for {len(result.aligned)} files...")
            benchmark.start("Trimming")
            result.trimmed = list(await trim_multiple_files(
                alignment_files=result.aligned,
                output_dir=os.path.join(out_dir, "trimmed_markers"),
                trimal_params=tools["trimal"]["params"],
                max_concurrent=config.threads,
                timeout=tools["trimal"]["timeout"],
            ) or [])
            benchmark.stop("Trimming")

        if result.trimmed and config.tree:
            from .phylogeny.run_iqtree import run_phylogeny_pipeline

            log.info("Starting phylogeny analysis...")
            result.phylogeny_dir = os.path.join(out_dir, "phylogeny")
            benchmark.start("Phylogeny")
            await asyncio.to_thread(
                run_phylogeny_pipeline,
                trimmed_files=result.trimmed,
                output_dir=result.phylogeny_dir,
                threads=config.threads,
                allow_missing=config.allow_missing,
                bootstrap=tools["iqtree"]["bootstrap"],
                model=tools["iqtree"]["model"],
                extra_args=tools["iqtree"]["extra_args"],
                report_dir=out_dir,
            )
            benchmark.stop("Phylogeny")
    except SplaceError:
        raise
    except Exception as exc:  # a step failed: the caller decides what to do
        raise SplaceError(f"An error occurred during processing: {exc}") from exc

    benchmark.save(input_dir=config.input_dir or config.ncbi_download_dir, file_count=len(genbank_files) + len(fasta_files))
    return _finish(config, result, programs, started)


def _finish(config: SplaceConfig, result: SplaceResult, programs: dict[str, str], started: float) -> SplaceResult:
    """Writes splace_run.json: what ran, with which parameters, and what it made."""
    result.seconds = round(time.time() - started, 3)
    result.summary_file = os.path.join(result.output_dir, "splace_run.json")
    summary = {
        "splace": __version__,
        "finished": time.strftime("%Y-%m-%dT%H:%M:%S%z"),
        "seconds": result.seconds,
        "parameters": config.to_dict(),
        "tool_parameters": tool_parameters(config),
        "programs": programs,
        "outputs": {k: v for k, v in asdict(result).items() if k not in ("summary_file", "seconds")},
    }
    with open(result.summary_file, "w", encoding="utf-8") as handle:
        json.dump(summary, handle, indent=2, ensure_ascii=False)
    log.info(f"Run summary: {result.summary_file}")
    return result
