#!/usr/bin/env python3
"""Write the refined bins of MAGScoT or Binette into the contig ids and keep only the contigs that are in a bin.

Usage: label_binned_contigs.py <refined.contig_to_bin.out> <table.tsv> <contigs.fasta> > binned.fasta

MAGScoT lists its refined bins in two columns: binnew (<output prefix>_cleanbin_<bin>) and contig
(<assembly>:bin_NA@contig_<number>, see contig_ids.py). A contig in bin 000001 becomes
<assembly>:bin_000001@contig_<number>. Binette has no header and the columns the other way round: contig
and bin (binette_bin1), which becomes the same bin_000001. The table records this for every contig. A run without bins
leaves the refined file empty, and gives an empty table and an empty FASTA here.

Only the Python standard library is used.
"""

import csv
import sys

CLEANBIN_PREFIX = "magscot_cleanbin_"
BINETTE_PREFIX = "binette_bin"


def refined_contigs(refined):
    """The lines of either tool's table as {"binnew": ..., "contig": ...}"""
    lines = list(csv.reader(refined, delimiter="\t"))
    if lines and "binnew" in lines[0]:
        return [dict(zip(lines[0], line)) for line in lines[1:]]
    return [{"binnew": bin_name, "contig": contig} for contig, bin_name in lines]


def bin_number(name):
    """000001 from MAGScoT's results/.../magscot_cleanbin_000001 or Binette's binette_bin1"""
    if name.startswith(BINETTE_PREFIX):
        return name[len(BINETTE_PREFIX):].zfill(6)
    return name.rsplit("/", 1)[-1].replace(CLEANBIN_PREFIX, "", 1)


def read_refined_bins(path):
    """One dict per binned contig, with the columns of the output table"""
    rows = []
    with open(path) as refined:
        for row in refined_contigs(refined):
            bin_id = bin_number(row["binnew"])
            assembly_and_old_bin, contig_id = row["contig"].split("@", 1)
            assembly_id = assembly_and_old_bin.split(":", 1)[0]
            rows.append(
                {
                    "binnew": row["binnew"],
                    "contig": row["contig"],
                    "assembly_id": assembly_id,
                    "contig_id": contig_id,
                    "bin_id": bin_id,
                    "seqname": f"{assembly_id}:bin_{bin_id}@{contig_id}",
                }
            )
    return rows


def write_table(path, rows):
    with open(path, "w", newline="") as table:
        if rows:
            writer = csv.DictWriter(table, fieldnames=rows[0], delimiter="\t", lineterminator="\n")
            writer.writeheader()
            writer.writerows(rows)


def write_binned_contigs(path, new_ids, out):
    """Copy the records of the contigs in new_ids to out, under their new id"""
    keep = False
    with open(path) as fasta:
        for line in fasta:
            if line.startswith(">"):
                new_id = new_ids.get(line[1:].split()[0])
                keep = new_id is not None
                if keep:
                    out.write(f">{new_id}\n")
            elif keep:
                out.write(line)


def main():
    refined, table, contigs = sys.argv[1:4]
    rows = read_refined_bins(refined)
    write_table(table, rows)
    write_binned_contigs(contigs, {row["contig"]: row["seqname"] for row in rows}, sys.stdout)


if __name__ == "__main__":
    main()
