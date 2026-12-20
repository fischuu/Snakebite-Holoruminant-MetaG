# Overview
This Snakemake pipeline for metagenomic data consists of several modules that cover a) read-based, b) contig-based
and c) MAG-based analyses as well as quantification, quality checks and a report for each module. It is written for
HPC systems with SLURM, and all software tools come in containers. The databases can be downloaded from one place, and
the paths in the configuration fit that download.

The pipeline is organised in modules, which can run one-by-one. Further, the user can also choose to
run individual tools, giving full flexibility on how to use and run the pipeline. An opt-in module
separates eukaryotic from prokaryotic contigs and bins the eukaryotic ones.

![Flow diagram of the pipeline](../flowchart/flowchart.png)

