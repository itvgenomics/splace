# SPLACE example notebooks

Jupyter notebooks that import the SPLACE Python package and call its
functions with the data as parameters. They were run and saved with their
outputs (tables, plots, methods texts); the files they write go to `output/`.

| Notebook | What it does |
|---|---|
| `01_tools_and_bold.ipynb` | Programs SPLACE finds (`tools_report`); COI records of *Trachinotus* from BOLD (`fetch_bold`), as FASTA and table |
| `02_barcoding_step_by_step.ipynb` | The 46 COI barcodes of the app's third tutorial: identity by the BOLD ID engine, codon alignment and trimming, saturation by codon position, ML tree, PTP, mPTP, GMYC, ASAP and ABGD, methods text |
| `03_bayesian_tree_and_dating.ipynb` | MrBayes tree (ModelFinder models by codon position), MCMCtree and r8s chronograms with a calibration (illustrative ages) |
| `04_mitogenomes_trachinotus.ipynb` | The article's first case study: genome workflow (`run`), codon alignment and saturation of the 13 genes, partitioned supermatrix, ML tree rooted on the outgroups |

```bash
conda env create -f environment.yml     # once, from the repository root
conda activate splace_env
splace-install-extras                    # mPTP, LSD2, ASAP, ABGD, r8s
jupyter lab examples/notebooks
```

Notebooks 1 and 2 need the internet (BOLD); notebook 4 downloads the
GenBank records once (or uses `examples/trachinotus/results/genbank`).
