"""SynGenes, imported without its start-up messages.

SynGenes prints "Module ... found and imported!" on stdout when it is
imported, which ends up in front of `splace --version` and in the output
of any pipeline that uses SPLACE as a library. Those messages are dropped;
if the import fails, they are shown with the error.
"""
import contextlib
import io
import sys

# SynGenes reads its tables with pandas/openpyxl on first use, inside the
# worker threads of the extraction: imported here once, so threads do not
# import openpyxl at the same time ("partially initialized module").
try:
    import openpyxl  # noqa: F401
    import pandas  # noqa: F401
except ImportError:  # pragma: no cover - SynGenes reports what is missing
    pass

_out = io.StringIO()
try:
    with contextlib.redirect_stdout(_out):
        from SynGenes import SynGenes  # noqa: F401
except BaseException:
    sys.stdout.write(_out.getvalue())
    raise
