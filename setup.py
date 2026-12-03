import re
from pathlib import Path

from setuptools import setup, find_packages

# The version is written once, in splace/__init__.py.
VERSION = re.search(r'__version__\s*=\s*"([^"]+)"', (Path(__file__).parent / "splace" / "__init__.py").read_text(encoding="utf-8")).group(1)

setup(
    name="splace",
    version=VERSION,
    description="SPLACE: split, align and concatenate organelle genes into phylogenies, as a command or a Python library",
    long_description=(Path(__file__).parent / "README.md").read_text(encoding="utf-8"),
    long_description_content_type="text/markdown",
    url="https://github.com/itvgenomics/splace",
    license="GPL-3.0",
    author="Renato Oliveira and Luan Rabelo",
    author_email="luan.rabelo@pq.itv.org",
    packages=find_packages(),
    # `splace` on the PATH after pip or conda install; `python -m splace` too.
    entry_points={"console_scripts": ["splace=splace.cli:main", "splace-install-extras=splace.install_extras:main"]},
    # The GMYC code (iTaxoTools, GPL-3.0) and its licence travel with the package.
    package_data={"splace._gmyc": ["LICENSE.txt"]},
    install_requires=[
        "biopython",
        "requests",
        "pandas",
        "openpyxl",
        "syngenes",
        "pyyaml",
        "seaborn",
        "matplotlib",
        # GMYC (pGMYC): ete3 + scipy; ClipKIT and PhyKIT are Python too.
        "scipy",
        "ete3",
        "clipkit",
        "phykit",
        # MAFFT, trimAl, IQ-TREE, RAxML-NG, MrBayes and PAML are binaries from
        # conda (environment.yml); mPTP, LSD2, ASAP, ABGD and r8s come from
        # splace-install-extras.
    ],
    python_requires=">=3.12",
)

