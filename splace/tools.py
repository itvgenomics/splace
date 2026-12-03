"""The external programs SPLACE runs: where they are, their versions and how
they are called.

Every analysis of SPLACE is done by a published program (MAFFT, trimAl,
IQ-TREE, PhyKIT, mPTP, ASAP, ABGD, LSD2, MrBayes, MCMCtree, r8s…). They are
looked for, in order, in:

1. the folder of the environment variable ``SPLACE_BIN_DIR``;
2. the ``PATH`` (the conda environment of ``environment.yml`` brings most of
   them; ``splace-install-extras`` installs mPTP, LSD2, ASAP, ABGD and r8s,
   which conda does not have, into the environment);
3. ``~/.splace/bin`` (``splace-install-extras`` outside conda);
4. ``GUI/tools/<platform>`` of a clone of the repository (the programs the
   desktop app ships).

    >>> from splace.tools import find_tool, tool_version
    >>> find_tool("mafft")
    '/usr/bin/mafft'
    >>> tool_version("mafft")
    '7.526'
"""
from __future__ import annotations

import logging
import os
import platform
import re
import shutil
import subprocess
import sys
from dataclasses import dataclass, field
from pathlib import Path
from typing import Callable, Mapping, Sequence

log = logging.getLogger("splace")


class ToolError(Exception):
    """A program is missing or failed. (A ``SplaceError`` for the callers of
    the pipeline: see :mod:`splace.pipeline`.)"""


@dataclass(frozen=True)
class ToolInfo:
    """One external program: its executable names, how it reports its
    version and how to install it."""

    label: str
    executables: tuple[str, ...]
    version_args: tuple[str, ...] | None = ("--version",)
    install: str = ""
    #: A Python module run as ``python -m <module>`` when no executable is found.
    module: str | None = None


TOOLS: dict[str, ToolInfo] = {
    "mafft": ToolInfo("MAFFT", ("mafft",), ("--version",), "conda install -c bioconda mafft"),
    "trimal": ToolInfo("trimAl", ("trimal",), ("--version",), "conda install -c bioconda trimal=1.5.0"),
    "iqtree": ToolInfo("IQ-TREE", ("iqtree3", "iqtree2", "iqtree"), ("--version",), "conda install -c bioconda iqtree"),
    "raxml-ng": ToolInfo("RAxML-NG", ("raxml-ng",), ("--version",), "conda install -c bioconda raxml-ng"),
    "clipkit": ToolInfo("ClipKIT", ("clipkit",), ("--version",), "pip install clipkit", module="clipkit"),
    "phykit": ToolInfo("PhyKIT", ("phykit", "pk"), ("--version",), "pip install phykit", module="phykit"),
    "mptp": ToolInfo("mPTP", ("mptp",), ("--version",), "splace-install-extras (github.com/Pas-Kapli/mptp)"),
    "asap": ToolInfo("ASAP", ("asap",), None, "splace-install-extras (iTaxoTools ASAPy sources)"),
    "abgd": ToolInfo("ABGD", ("abgd",), None, "splace-install-extras (iTaxoTools ABGDpy sources)"),
    "lsd2": ToolInfo("LSD2", ("lsd2",), ("-V",), "splace-install-extras (github.com/tothuhien/lsd2)"),
    "mrbayes": ToolInfo("MrBayes", ("mb", "mb3", "mrbayes"), ("-v",), "conda install -c bioconda mrbayes"),
    "mcmctree": ToolInfo("MCMCtree", ("mcmctree",), None, "conda install -c bioconda paml"),
    "baseml": ToolInfo("BASEML", ("baseml",), None, "conda install -c bioconda paml"),
    # `-v` alone leaves r8s waiting for commands; `-b` ends it.
    "r8s": ToolInfo("r8s", ("r8s",), ("-b", "-v"), "splace-install-extras (sourceforge.net/projects/r8s)"),
}


def _platform_folder() -> str:
    return {"Windows": "win", "Darwin": "mac"}.get(platform.system(), "linux")


def search_dirs() -> list[str]:
    """Folders searched before and after the PATH (see the module docs)."""
    first = [os.environ["SPLACE_BIN_DIR"]] if os.environ.get("SPLACE_BIN_DIR") else []
    extras = Path.home() / ".splace" / "bin"  # splace-install-extras outside conda
    repo = Path(__file__).resolve().parent.parent / "GUI" / "tools" / _platform_folder()
    return first + [str(d) for d in (extras, repo) if d.is_dir()]


def find_tool(name: str) -> str | None:
    """Path of the program ``name`` (a key of :data:`TOOLS`, e.g. ``"iqtree"``,
    or any executable name), or ``None`` when it is not installed."""
    info = TOOLS.get(name)
    exes = info.executables if info else (name,)
    dirs = search_dirs()
    suffix = ".exe" if os.name == "nt" else ""
    for d in dirs[:1] if os.environ.get("SPLACE_BIN_DIR") else []:
        for exe in exes:
            p = os.path.join(d, exe + suffix)
            if os.path.isfile(p) and os.access(p, os.X_OK):
                return p
    for exe in exes:
        found = shutil.which(exe)
        if found:
            return found
    for d in dirs:
        for exe in exes:
            for p in (os.path.join(d, exe + suffix), os.path.join(d, exe, exe + suffix)):
                if os.path.isfile(p) and os.access(p, os.X_OK):
                    return p
    return None


def tool_command(name: str) -> list[str]:
    """The command that starts ``name`` (its path, or ``python -m module``
    for Python tools installed as modules). Raises :class:`ToolError` with
    the install hint when it is missing."""
    path = find_tool(name)
    if path:
        return [path]
    info = TOOLS.get(name)
    if info and info.module:
        try:
            __import__(info.module)
            return [sys.executable, "-m", info.module]
        except ImportError:
            pass
    label = info.label if info else name
    hint = f" Install it: {info.install}." if info and info.install else ""
    raise ToolError(f"{label} not found (PATH, SPLACE_BIN_DIR or GUI/tools).{hint}")


_VERSIONS: dict[str, str | None] = {}

#: Versions of the programs that print none (the releases SPLACE installs).
KNOWN_VERSIONS = {"mcmctree": None, "baseml": None, "asap": None, "abgd": None}


def tool_version(name: str) -> str | None:
    """Version the program prints (``"3.2.10"``), or ``None``."""
    if name in _VERSIONS:
        return _VERSIONS[name]
    info = TOOLS.get(name)
    version = None
    if info is None or info.version_args is None:
        version = KNOWN_VERSIONS.get(name)
    else:
        try:
            cmd = tool_command(name)
            out = subprocess.run(cmd + list(info.version_args), capture_output=True, text=True, timeout=30, stdin=subprocess.DEVNULL)
            m = re.search(r"v?(\d+\.\d+(?:\.\d+)?(?:[.\-]?rev\d+)?[a-z]?)", out.stdout + "\n" + out.stderr)
            version = m.group(1) if m else None
        except (ToolError, OSError, subprocess.SubprocessError):
            version = None
    _VERSIONS[name] = version
    return version


@dataclass
class ToolRun:
    """One finished call of a program."""

    tool: str
    args: list[str]
    returncode: int
    stdout: str
    stderr: str
    cwd: str

    @property
    def command(self) -> str:
        return " ".join([TOOLS[self.tool].executables[0] if self.tool in TOOLS else self.tool, *self.args])


def run_tool(
    name: str,
    args: Sequence[str],
    cwd: str | os.PathLike,
    *,
    env: Mapping[str, str] | None = None,
    ok_codes: Sequence[int] = (0,),
    on_line: Callable[[str], None] | None = None,
    timeout: float | None = None,
) -> ToolRun:
    """Runs program ``name`` with ``args`` in ``cwd``.

    ``env`` adds variables to the environment (e.g. ``PATH``), ``ok_codes``
    are the exit codes that mean success (r8s always ends with 1),
    ``on_line`` receives each line of the output as it comes. Raises
    :class:`ToolError` with the last lines when the program fails."""
    cmd = tool_command(name) + [str(a) for a in args]
    full_env = dict(os.environ)
    if env:
        full_env.update(env)
    log.debug("$ %s (in %s)", " ".join(cmd), cwd)
    proc = subprocess.Popen(cmd, cwd=str(cwd), env=full_env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                            stdin=subprocess.DEVNULL, text=True, errors="replace", bufsize=1)
    lines: list[str] = []
    assert proc.stdout is not None
    for line in proc.stdout:
        lines.append(line)
        if on_line:
            on_line(line.rstrip("\n"))
    code = proc.wait(timeout=timeout)
    out = "".join(lines)
    result = ToolRun(name, [str(a) for a in args], code, out, "", str(cwd))
    if code not in ok_codes:
        tail = "\n".join(out.strip().splitlines()[-15:])
        raise ToolError(f"{TOOLS[name].label if name in TOOLS else name} failed (exit code {code}):\n{tail}")
    return result


def check_tools(names: Sequence[str]) -> dict[str, str]:
    """Paths of ``names``; :class:`ToolError` lists every missing one."""
    found, missing = {}, []
    for n in names:
        try:
            found[n] = " ".join(tool_command(n))
        except ToolError:
            missing.append(f"{TOOLS[n].label} ({TOOLS[n].install})" if n in TOOLS else n)
    if missing:
        raise ToolError("Not found: " + "; ".join(missing))
    return found


@dataclass
class ToolsReport:
    """What :func:`tools_report` found: name → (path or None, version)."""

    tools: dict[str, tuple[str | None, str | None]] = field(default_factory=dict)

    def __str__(self) -> str:
        rows = []
        for n, (path, version) in self.tools.items():
            rows.append(f"{TOOLS[n].label:<10} {version or '':<10} {path or 'NOT FOUND  → ' + TOOLS[n].install}")
        return "\n".join(rows)


def tools_report() -> ToolsReport:
    """Every program SPLACE can use, with its path and version."""
    rep = ToolsReport()
    for n in TOOLS:
        try:
            path = " ".join(tool_command(n))
        except ToolError:
            path = None
        rep.tools[n] = (path, tool_version(n) if path else None)
    return rep
