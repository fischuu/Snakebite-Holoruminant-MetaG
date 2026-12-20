#!/usr/bin/env python3
"""One table with a line per dereplicated genome (MAG): where it is from, its size, quality, taxonomy and RNA genes.

Usage: mag_summary.py <folder with the genomes> <quality_report.tsv of CheckM2> <gtdbtk.summary.tsv of GTDB-Tk>
           <genome_stats.tsv of DRAM> > mags.tsv

The facts about a genome are spread over the results of several tools, each with its own way to write the name of
the genome. This table has them side by side:

  genome, assembly_id, bin_id     the genome is <assembly_id>:bin_<bin_id>, as dRep kept it
  size_bp, contigs, n50_bp, gc_percent     counted here from the genome's FASTA
  completeness, contamination     CheckM2, in percent
  quality     High (completeness >= 90, contamination < 5), Medium (>= 50, < 10) or Low, as in the report. MIMAG also
              wants the rRNA genes and 18 tRNAs for High, which are in the last columns to judge
  classification, domain ... species     GTDB-Tk
  rrna_5s, rrna_16s, rrna_23s, trnas     DRAM's genome_stats.tsv, as DRAM wrote them

NA stands for what a tool has no line or no column for. A table of a tool may be empty, but a genome that CheckM2
doesn't know stops the script, as then the tables are not from the same run.

Only the Python standard library is used.
"""

import csv
import gzip
import sys
from pathlib import Path

RANKS = {"d": "domain", "p": "phylum", "c": "class", "o": "order", "f": "family", "g": "genus", "s": "species"}
DRAM_COLUMNS = {"rrna_5s": "5S rRNA", "rrna_16s": "16S rRNA", "rrna_23s": "23S rRNA", "trnas": "tRNA count"}
COLUMNS = [
    "genome", "assembly_id", "bin_id", "size_bp", "contigs", "n50_bp", "gc_percent", "completeness", "contamination",
    "quality", "classification", *RANKS.values(), *DRAM_COLUMNS,
]  # fmt: skip


def genome_name(file_name):
    """The name of a genome without the endings that the tools keep or drop: a1:bin_000001.fa.gz -> a1:bin_000001"""
    name = Path(str(file_name)).name
    for ending in (".gz", ".fa", ".fna", ".fasta"):
        if name.endswith(ending):
            name = name[: -len(ending)]
    return name


def fasta_statistics(path):
    """Size, number of contigs, N50 and GC content (percent of A, C, G and T) of a FASTA, gzipped or not"""
    lengths, gc, acgt = [], 0, 0
    opener = gzip.open if str(path).endswith(".gz") else open
    with opener(path, "rt") as fasta:
        for line in fasta:
            if line.startswith(">"):
                lengths.append(0)
            elif lengths:
                sequence = line.strip().upper()
                lengths[-1] += len(sequence)
                gc += sequence.count("G") + sequence.count("C")
                acgt += sum(sequence.count(base) for base in "ACGT")
    size, n50, running = sum(lengths), 0, 0
    for length in sorted(lengths, reverse=True):
        running += length
        if running * 2 >= size:
            n50 = length
            break
    return {
        "size_bp": size,
        "contigs": len(lengths),
        "n50_bp": n50,
        "gc_percent": f"{100 * gc / acgt:.2f}" if acgt else "NA",
    }


def quality_class(completeness, contamination):
    """High, Medium or Low by completeness and contamination, with the limits of the report. NA without numbers"""
    try:
        completeness, contamination = float(completeness), float(contamination)
    except (TypeError, ValueError):
        return "NA"
    if completeness >= 90 and contamination < 5:
        return "High"
    if completeness >= 50 and contamination < 10:
        return "Medium"
    return "Low"


def ranks(classification):
    """GTDB's d__...;p__...;s__... as {"domain": ..., "species": ...}. NA for a rank that is missing or empty"""
    found = dict.fromkeys(RANKS.values(), "NA")
    for part in str(classification or "").split(";"):
        letter, separator, name = part.strip().partition("__")
        if separator and letter in RANKS and name:
            found[RANKS[letter]] = name
    return found


def read_table(path, name_column):
    """The rows of a tab-separated table by genome_name() of one column. An empty file gives no rows"""
    with open(path, newline="") as table:
        rows = list(csv.DictReader(table, delimiter="\t"))
    if rows and name_column not in rows[0]:
        sys.exit(f"{path} has no column {name_column}. Its columns: {', '.join(rows[0])}")
    return {genome_name(row[name_column]): row for row in rows}


def rows_by_ending(rows, genomes):
    """Give each row to the genome that its name ends with, the longest if several fit

    DRAM puts the name of the FASTA in front of the name of the genome, so its names only end like ours.
    """
    found = {}
    for name, row in rows.items():
        fitting = [genome for genome in genomes if name.endswith(genome)]
        if fitting:
            found[max(fitting, key=len)] = row
    return found


def main(arguments):
    if len(arguments) != 4:
        sys.exit(__doc__)
    folder, checkm2_path, gtdbtk_path, dram_path = arguments
    files = sorted(file for file in Path(folder).iterdir() if file.name.endswith((".fa", ".fa.gz")))
    if not files:
        sys.exit(f"{folder} has no genomes (*.fa.gz)")
    genomes = [genome_name(file) for file in files]
    checkm2 = read_table(checkm2_path, "Name")
    gtdbtk = read_table(gtdbtk_path, "user_genome")
    dram = rows_by_ending(read_table(dram_path, "genome"), genomes)
    unknown = [genome for genome in genomes if genome not in checkm2]
    if unknown:
        sys.exit(
            f"{checkm2_path} has no line for {len(unknown)} of {len(genomes)} genomes in {folder}, such as "
            f"{unknown[0]}. The table is from another set of genomes: run CheckM2 again."
        )

    out = csv.DictWriter(sys.stdout, fieldnames=COLUMNS, delimiter="\t", lineterminator="\n", restval="NA")
    out.writeheader()
    for file, genome in zip(files, genomes):
        assembly_id, _, bin_name = genome.rpartition(":")
        quality, taxonomy, rna = checkm2[genome], gtdbtk.get(genome, {}), dram.get(genome, {})
        out.writerow({
            "genome": genome,
            "assembly_id": assembly_id or "NA",
            "bin_id": bin_name[len("bin_") :] if bin_name.startswith("bin_") else bin_name,
            **fasta_statistics(file),
            "completeness": quality.get("Completeness", "NA"),
            "contamination": quality.get("Contamination", "NA"),
            "quality": quality_class(quality.get("Completeness"), quality.get("Contamination")),
            "classification": taxonomy.get("classification") or "NA",
            **ranks(taxonomy.get("classification")),
            **{column: rna.get(theirs) or "NA" for column, theirs in DRAM_COLUMNS.items()},
        })  # fmt: skip
    print(f"{len(genomes)} genomes, {len(gtdbtk)} with a taxonomy, {len(dram)} in DRAM's table", file=sys.stderr)


if __name__ == "__main__":
    main(sys.argv[1:])
