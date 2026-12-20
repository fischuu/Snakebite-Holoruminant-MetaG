#!/usr/bin/env python3
"""Print what the Snakefile puts in front of every rule's command (shell.prefix), as Bash gets it

Tests that run the command of a rule without Snakemake start their script with it, so that debug, job_tmp, stage_database
and the trap at the end are the real ones:

    python3 tests/shell_prefix/prefix.py > prefix.sh
"""
import re
import sys
from pathlib import Path


def shell_prefix(snakefile):
    """The text of shell.prefix() in a Snakefile, with the doubled braces as single ones, as Snakemake fills it in"""
    block = re.search(r"(?ms)^shell\.prefix\((.*?)^\)", Path(snakefile).read_text())
    if not block:
        raise SystemExit(f"{snakefile} has no shell.prefix()")
    # The block is nothing but string literals next to each other
    return eval("(" + block[1] + ")", {"__builtins__": {}}).format()


if __name__ == "__main__":
    default = Path(__file__).resolve().parents[2] / "workflow" / "Snakefile"
    print(shell_prefix(sys.argv[1] if len(sys.argv) > 1 else default))
