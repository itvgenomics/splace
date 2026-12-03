#!/usr/bin/env python3
"""SPLACE from a checkout of the repository (`python splace.py --help`), as
the containers call it. Installed with pip or conda, the same command is
`splace`; inside Python, `from splace import SplaceConfig, run`."""
import sys

from splace.cli import main

if __name__ == "__main__":
    sys.exit(main())
