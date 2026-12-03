"""`python -m splace`: the same as the `splace` command."""
import sys

from .cli import main

sys.exit(main())
