#!/usr/bin/env python3
"""Write the genome of every gene into DRAM's annotation table, so that DRAM's distill summarizes per genome.

Usage: fix_annotations.py <annotations.tsv> <annotations.fixed.tsv>

DRAM gets all genomes as one FASTA here, and its second column ("fasta") then has the same value for every gene, so
distill would make one row for everything. The id of a gene, in the first column, has the id of its contig in it,
<assembly>:bin_<number>@contig_<number>, and the part before the @ becomes the second column. The header, and a line
with one column only, are copied as they are.

Only the Python standard library is used.
"""

import sys


def with_genome(line):
    """A line of the table with the part of its first column before the @ as its second column"""
    parts = line.rstrip("\n").split("\t")
    if len(parts) > 1:
        parts[1] = parts[0].split("@")[0]
    return "\t".join(parts) + "\n"


def main(arguments):
    if len(arguments) != 2:
        sys.exit(__doc__)
    with open(arguments[0]) as table, open(arguments[1], "w") as fixed:
        fixed.write(table.readline())
        fixed.writelines(with_genome(line) for line in table)


if __name__ == "__main__":
    main(sys.argv[1:])
