# Tests

Checks to run when you change the pipeline. Part I of the book explains these kinds of tests in the chapter "Testing a workflow".

| Test | What it proves | What it needs | How long |
|------|----------------|---------------|----------|
| `functions/run.py --prove`, `functions/run.R --prove` | Every function of the pipeline does what it should, and a test notices if one does nothing. See `functions/README.md` | Python with pandas, R with the packages of the reports | Under a minute |
| `escalation/run_test.sh` | A failing command stops its rule, and a failed job escalates to a bigger SLURM job with one attempt per resource set | Docker | About 10 minutes |
| `diamond_staging/run_test.sh` | The DIAMOND rules take their database from the right place in each storage situation, including when nothing can be copied | Docker | A few minutes |
| `reports/run_test.sh [real project] [real project with metaSPAdes]` | All module reports build as on a compute node (no network, read-only image, not root), their numbers are right, an unexpected file costs only the section of its tool, and each kind of resource suggestion comes out as it should | Docker, the image `rocker/verse` | About 10 minutes under emulation |
| `reports/check_module_targets.py <pipeline folder> [snakemake]` | The target of each module makes its own report and no other, without a loop, in a dry run. `reports/run_test.sh` also runs this if it finds Snakemake | Snakemake | About a minute |
| `resources/check_resource_sets.py [config] [escalation]` | Every resource set fits the published limits of CSC's Roihu, and every set in `escalation.yaml` exists | PyYAML | A moment |
| `krona/run_test.sh` | The options of the Krona rule draw a Kraken2 report correctly, and a report with many taxa gives only the chart | Docker, a download of 30 MB | Under a minute, plus the container |
| `checksums/run_test.sh [image]` | `resources/checksums/`: the checksum lists agree with md5sum and tar, also after a dropped connection; the check finds missing, cut-off, changed, unreadable and extra files, wrong links and a missing download; and the commands it prints repair them. `downloads.tsv` has the addresses of `docs/02-Installation.md` | Docker, the image `python:3.6-slim` | Under a minute |
| `result_checksums/run_test.sh [image]` | `workflow/scripts/result_checksums.py`: the results of each job get into the list of their folder, for every kind of output, also on SLURM and after a failed run; an older project doesn't run anything again; and the check finds missing, changed and unreadable files in a copy | Docker | About 5 minutes |
| `no_bins/run_test.sh [image]` | Bakta, DRAM and Proteinortho in `mag_annotate` cope with assemblies without bins, with short contigs only, and with a single assembly that has proteins, and a damaged file still stops the run. The three tools are stand-ins that fail where the real ones do | Docker | A few minutes |
| `nonpareil/run_test.sh` | The Nonpareil rule copes with libraries with few, very few and no reads, an incomplete file still stops it, and the summary works without any curve | Docker | About a minute, plus the container |
| `real_tools/check_results.py <project>` | The results of a project with the real tools are the same as those stored in `real_tools/expected.tsv` | A finished project | Under a minute |
| `real_tools/run_test.sh <subsets> <new project>` | The same, from scratch: the pipeline's rules with the real tools on 1 million read pairs per sample, up to the MAG catalogue, and some annotation | Docker, the example reads, about 40 GB | Hours under emulation |

The escalation test runs the real `workflow/Snakefile` and rules on a real SLURM cluster in a container (`book/examples/minicluster`), with a stand-in for one tool. It needs no data or databases. The DIAMOND test runs the real rules with a stand-in for `diamond`, in the same container. The Krona and Nonpareil tests use the real tool in its real container, and they read the options or the whole commands from the rule.

`real_run/` isn't a test yet: it runs the whole pipeline on a real cluster with the example data and records the run, see `real_run/README.md`. The expected results of the tools with large databases will come from such a run.
