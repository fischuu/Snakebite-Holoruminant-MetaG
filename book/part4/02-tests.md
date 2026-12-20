# The tests in the repository {#sec-tests-in-repo}

`tests/` holds checks to run when you change the pipeline, and `tests/README.md` lists them. @sec-testing explains the different kinds of tests in general.

## The tests of the functions {#sec-function-tests}

`tests/functions/` tests every function by itself: the Python functions in the Snakefile, the rules and the scripts, and the R functions that all reports share. This takes less than a minute, and it needs no data, container or cluster, so it is the first test to run after a change. `tests/functions/README.md` explains how to write one.

`run.py` and `run.R` name every function that no test calls. With `--prove` they also check the tests: they replace one function after the other by one that does nothing, and one of its tests has to fail. Without this, a test that calls a function and never looks at the result would count as well.

A function that gets a file name wrong can pass every dry run, because the wrong name is used everywhere. Its test compares the name with one that was written down by hand. What these tests can't find are mistakes in the shell commands and in the options of the tools, and the tests below are for that.

## The escalation test

`tests/escalation/run_test.sh` needs only Docker. It runs the real `workflow/Snakefile` and rules on a real SLURM cluster in a container, with a stand-in `bgzip` that fails when a job has too little memory. It checks that a failing command stops its rule, that a rule with two resource sets gets a new and bigger SLURM job, that no retry happens inside a job, that each resource set gets one attempt, and that a rule with one resource set isn't retried. It takes about ten minutes, most of which is Snakemake waiting between its status checks.

## The DIAMOND test

`tests/diamond_staging/run_test.sh` needs only Docker. It runs the real rules `read_annotate__diamond__assign` and `contig_annotate__diamond__assign` with a stand-in for `diamond`. It checks where the database comes from in each situation: without any fast storage, with one and with two resource sets, with `copy_dbs: "False"`, and with a copy in `/dev/shm` or on the local disk. It also checks that each job copies into a folder of its own, leaves another job's copy alone, and removes its copy also when DIAMOND fails. On the rules before version 0.4.69, 8 of its checks fail.

## The Krona test

`tests/krona/run_test.sh` uses the real Krona in its container with the pipeline's taxonomy, and it reads the options from the rule. It draws a small report written by hand, and checks that each organism has its reads. It also draws a report with 10,500 taxa, and checks that this gives only the chart, and no folder with one file per taxon. On the rule before version 0.6.4, this check fails, and on the rule before version 0.4.69, all checks on the charts fail.

## The Nonpareil test

`tests/nonpareil/run_test.sh` uses the real Nonpareil in its container and takes the commands from the rule. Its reads are made up, so it needs no data. It checks that a library with 10,000 reads gets 1000 query reads, that a library with fewer gets 10% of its reads, and that libraries with 999 reads and without any are skipped with a warning. An incomplete file must still stop the rule. It also checks the summary, with and without any curve. On the rule before version 0.6.5, 16 of its checks fail.

## The test of assemblies without bins

`tests/no_bins/run_test.sh` runs the rules of `mag_annotate` that work per assembly, on an assembly without bins, on one with only short contigs, and on two good ones. Bakta, DRAM and Proteinortho are stand-ins here: small scripts that stop with an error where the real tools do. So the test needs no database, but it can't show that a new version of a tool behaves the same. It also checks that a damaged file still stops the run. On the rules before version 0.6.13, 11 of its checks fail.

## The checksum tests

`tests/checksums/run_test.sh` tests the check of the databases from @sec-check-databases. `tests/result_checksums/run_test.sh` tests the checksums of the results from @sec-result-checksums. It first runs rules with every kind of output: folders, temporary files, flag files and links. It damages a copy in several ways, and checks that each is found. Then it runs the pipeline itself on real SLURM, and checks that a project from before doesn't run anything again. Both need only Docker.

## The real results

`tests/real_tools/` stores the numbers from the run in @sec-tutorial as a test. It has two parts.

`check_results.py <project>` reads 41 numbers from the results of a project and compares them with `expected.tsv`. These include the reads before and after fastp, the reads on the host, the clean reads, the contigs, bases and bins of each assembly, the genomes of dRep, the genes from Prodigal and the contigs classified by Tiara. It only takes a moment. A file that's missing or cut off counts as a failure.

`run_test.sh <subsets> <new project>` makes such a project from scratch and then runs the check. This takes hours under emulation.

Each number has a tolerance in `expected.tsv`. It's 0 up to the clean reads, where tools give the same result each time. It's 5% for the assemblies and for all that directly follows from their contigs, such as the genes from Prodigal and the contigs from Tiara. And it's 50% for the number of bins, but at least one bin. These tolerances come from a second, real run, which @sec-tutorial-repeat describes: with identical clean reads, MEGAHIT made one more contig, Prodigal found one more gene, and MetaBAT2 found one more bin.

When a difference is right, because you meant to change something, run `check_results.py <project> --write`, and say why in the commit. Look at the differences first, as this is the whole point of the test. When a number changes, ask why.

It runs on the small data of @sec-tutorial, so it can't say anything about the tools in @sec-tutorial-waiting.

## The complete run

`tests/real_run/` isn't a test yet. It runs the whole pipeline on a real cluster with the example data, stage by stage, and packs a record of the run into one small archive. The expected results of the tools with large databases will come from this, in the same way as above.
