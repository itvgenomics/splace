"""``splace-install-extras``: the programs SPLACE uses that conda does not
have, installed from their official releases or sources.

- mPTP 0.2.5 (Kapli et al. 2017): the official binaries (Linux x86-64 and
  aarch64, macOS arm64; 0.2.4 for Intel Macs);
- LSD2 2.4.1 (To et al. 2016): the official binaries (Linux, macOS);
- ASAP and ABGD (Puillandre et al. 2021, 2012): compiled from the C sources
  kept by iTaxoTools (ASAPy, ABGDpy; GPL-3), as the desktop app does;
- r8s 1.81 (Sanderson 2003): compiled from the SourceForge release (C and
  Fortran: needs gcc and gfortran; ``environment.yml`` brings them).

They go to ``$CONDA_PREFIX/bin`` inside a conda environment, else to
``~/.splace/bin`` (which SPLACE also searches).

    splace-install-extras            # all of them
    splace-install-extras mptp r8s   # some
"""
from __future__ import annotations

import argparse
import io
import logging
import os
import platform
import shutil
import stat
import subprocess
import sys
import tarfile
import tempfile
import urllib.request
from pathlib import Path

log = logging.getLogger("splace")

ASAP_REV = "7cd38ba422513ee4ab0f4b4672a661edee89dd45"
ABGD_REV = "7452ec25f5523479f0850dc97d32e59f3c1b2d3f"
R8S_URL = "https://sourceforge.net/projects/r8s/files/r8s1.81.tar.gz/download"
R8S_OBJECTS = ("DrawTree TreeSim moment ConstrOpt MyUtilities WuLi DistrFuncs NRCvectorUtils distance penalty ObjFunc main "
               "relativeRates ReadNexusFile2 memory root3taxa TimeAlgorithms nextToken2 storeNexusFile MinND TreeUtils structures "
               "ancestral covarion TNwrapper").split()
EXTRAS = ("mptp", "lsd2", "asap", "abgd", "r8s")


def default_bin_dir() -> Path:
    prefix = os.environ.get("CONDA_PREFIX")
    if prefix and os.name != "nt":
        return Path(prefix) / "bin"
    return Path.home() / ".splace" / "bin"


def _download(url: str) -> bytes:
    req = urllib.request.Request(url, headers={"User-Agent": "SPLACE/4 (https://github.com/itvgenomics/splace)"})
    with urllib.request.urlopen(req, timeout=300) as r:
        return r.read()


def _install(src: Path, dest: Path) -> Path:
    dest.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(src, dest)
    dest.chmod(dest.stat().st_mode | stat.S_IXUSR | stat.S_IXGRP | stat.S_IXOTH)
    log.info("installed %s", dest)
    return dest


def _machine() -> tuple[str, str]:
    system = {"Darwin": "macos", "Linux": "linux"}.get(platform.system(), platform.system().lower())
    arch = {"x86_64": "x86_64", "amd64": "x86_64", "arm64": "aarch64", "aarch64": "aarch64"}.get(platform.machine().lower(), platform.machine())
    return system, arch


def install_mptp(bin_dir: Path, work: Path) -> Path:
    system, arch = _machine()
    version = "0.2.4" if (system, arch) == ("macos", "x86_64") else "0.2.5"
    name = f"mptp-{version}-{system}-{arch}"
    data = _download(f"https://github.com/Pas-Kapli/mptp/releases/download/v{version}/{name}.tar.gz")
    with tarfile.open(fileobj=io.BytesIO(data)) as tar:
        tar.extractall(work / "mptp", filter="data")
    exe = next(p for p in (work / "mptp").rglob("mptp") if p.is_file())
    return _install(exe, bin_dir / "mptp")


def install_lsd2(bin_dir: Path, work: Path) -> Path:
    system, _ = _machine()
    asset = "lsd2_mac" if system == "macos" else "lsd2_unix"
    tmp = work / asset
    tmp.write_bytes(_download(f"https://github.com/tothuhien/lsd2/releases/download/v.2.4.1/{asset}"))
    return _install(tmp, bin_dir / "lsd2")


def _fetch_tar(url: str, dest: Path) -> Path:
    dest.mkdir(parents=True, exist_ok=True)
    with tarfile.open(fileobj=io.BytesIO(_download(url))) as tar:
        tar.extractall(dest, filter="data")
    return next(p for p in dest.iterdir() if p.is_dir())


def _cc() -> str:
    for cc in (os.environ.get("CC"), "gcc", "cc", "clang"):
        if cc and shutil.which(cc.split()[0]):
            return cc
    raise RuntimeError("No C compiler found (conda install -c conda-forge c-compiler).")


def install_asap_abgd(bin_dir: Path, work: Path, which=("asap", "abgd")) -> list[Path]:
    cc = _cc()
    # Old C (functions used before their declaration), an error in recent
    # compilers: clang and gcc are told to accept it, each in its own way.
    version = subprocess.run([*cc.split(), "--version"], capture_output=True, text=True).stdout
    if "clang" in version:
        flags = ["-O2", "-w", "-Wno-error=implicit-function-declaration", "-Wno-error=int-conversion",
                 "-Wno-error=incompatible-function-pointer-types", "-DMACOSX" if platform.system() == "Darwin" else "-DLINUX"]
    else:
        flags = ["-O2", "-w", "-fpermissive", "-DLINUX"]
    out = []
    if "asap" in which:
        src = _fetch_tar(f"https://codeload.github.com/iTaxoTools/ASAPy/tar.gz/{ASAP_REV}", work / "asapy") / "src" / "asap"
        (src / "wrapio.h").write_text("/* SPLACE: plain stdio (no Python wrapper) */\n")
        files = ["oldfns.c", "asap.c", "asap_common.c", "asap_core.c", "gdtosvg.c", "draw.c"]
        subprocess.run([*cc.split(), *flags, "-o", str(work / "asap"), *files, "-lm"], cwd=src, check=True)
        out.append(_install(work / "asap", bin_dir / "asap"))
    if "abgd" in which:
        src = _fetch_tar(f"https://codeload.github.com/iTaxoTools/ABGDpy/tar.gz/{ABGD_REV}", work / "abgdpy") / "src" / "abgd"
        files = ["abgdCore.c", "bionjcabgd.c", "main_abgd.c"]
        subprocess.run([*cc.split(), *flags, "-o", str(work / "abgd"), *files, "-lm"], cwd=src, check=True)
        out.append(_install(work / "abgd", bin_dir / "abgd"))
    return out


def install_r8s(bin_dir: Path, work: Path) -> Path:
    cc = _cc()
    fc = next((f for f in (os.environ.get("FC"), "gfortran") if f and shutil.which(f.split()[0])), None)
    if fc is None:
        raise RuntimeError("r8s needs gfortran (conda install -c conda-forge fortran-compiler).")
    src = _fetch_tar(R8S_URL, work / "r8s") / "src"
    for f in R8S_OBJECTS:
        subprocess.run([*cc.split(), "-O2", "-w", "-std=gnu89", "-fcommon", "-c", f"{f}.c", "-o", f"{f}.o"], cwd=src, check=True)
    for f in ("blas", "tn"):
        subprocess.run([*fc.split(), "-O2", "-w", "-std=legacy", "-c", f"{f}.f", "-o", f"{f}.o"], cwd=src, check=True)
    objs = [f"{f}.o" for f in R8S_OBJECTS] + ["blas.o", "tn.o"]
    static = ["-static-libgfortran", "-static-libgcc"] if platform.system() == "Darwin" else []
    subprocess.run([*fc.split(), "-o", "r8s", *objs, "-lm", *static], cwd=src, check=True)
    return _install(src / "r8s", bin_dir / "r8s")


def install(names=EXTRAS, bin_dir: str | os.PathLike | None = None) -> dict[str, str]:
    """Installs ``names`` (``mptp``, ``lsd2``, ``asap``, ``abgd``, ``r8s``);
    returns name → path, or the error for those that failed."""
    if os.name == "nt":
        raise RuntimeError("On Windows, use the SPLACE desktop app's tools folder (GUI/tools/win) with SPLACE_BIN_DIR.")
    target = Path(bin_dir) if bin_dir else default_bin_dir()
    done: dict[str, str] = {}
    with tempfile.TemporaryDirectory(prefix="splace_extras_") as tmp:
        work = Path(tmp)
        for n in names:
            try:
                if n == "mptp":
                    done[n] = str(install_mptp(target, work))
                elif n == "lsd2":
                    done[n] = str(install_lsd2(target, work))
                elif n in ("asap", "abgd"):
                    done[n] = str(install_asap_abgd(target, work, (n,))[0])
                elif n == "r8s":
                    done[n] = str(install_r8s(target, work))
                else:
                    done[n] = f"unknown program (choose from {', '.join(EXTRAS)})"
            except Exception as exc:  # one failure does not stop the others
                done[n] = f"FAILED: {exc}"
    return done


def main(argv=None) -> int:
    p = argparse.ArgumentParser(prog="splace-install-extras", description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("programs", nargs="*", default=list(EXTRAS), help=f"Programs to install (default: {' '.join(EXTRAS)}).")
    p.add_argument("--bin-dir", default=None, help="Where to put them (default: $CONDA_PREFIX/bin or ~/.splace/bin).")
    args = p.parse_args(argv)
    logging.basicConfig(level=logging.INFO, format="%(message)s")
    result = install(args.programs, args.bin_dir)
    for n, path in result.items():
        print(f"{n:6} {path}")
    return 1 if any(v.startswith(("FAILED", "unknown")) for v in result.values()) else 0


if __name__ == "__main__":
    sys.exit(main())
