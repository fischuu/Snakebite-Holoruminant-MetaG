# Troubleshooting

The handbook has a chapter on this, with more cases and the commands to look into a failed job:
`book/part3/11-troubleshooting.md`. This page has the problems that came up most often.

## Where to look

1. Snakemake's own output: the block `Error in rule` names the rule, its log and the SLURM job.
2. The rule's log, next to the result. A long job keeps the log of each failed attempt as `<log>.try<number>`.
3. The job's log in `.snakemake/slurm_logs/rule_<name>/<wildcards>/<jobid>.log`.
4. SLURM: `sacct -j <jobid> --format=JobID,State,ExitCode,ReqMem,MaxRSS,Elapsed,Timelimit`. With `OUT_OF_MEMORY` or
   `TIMEOUT` the log of the tool just stops, without any message.

## Starting the pipeline

*The reads module doesn't finish*

1. Check the SLURM output in `.snakemake/slurm_logs`.
2. Check the folders bound into the container (`-B`) in `run_Snakebite-Holoruminant-MetaG.sh`: do they all exist? A
   file that "doesn't exist" although you can see it is usually in a folder that isn't bound.

*The pipeline stops at once with a message about a setting or the sample sheet*

The start checks the sample sheet and the settings, and names what is wrong: a library or a read file that is listed
twice, a name with other characters than letters, digits, `_` and `-`, a switch that is neither on nor off, a
method of CoverM that can't be combined. Correct the file that the message names.

*Every SLURM job stops at once*

Snakemake 9.14.0 to 9.14.4 stop every SLURM job, so the pipeline refuses to start with them. On Roihu the run script
loads `snakemake/9.27.1`.

*`[WARN]` lines about `escalation.yaml` at the start*

A line of your project's `config/escalation.yaml` names a rule that doesn't exist (any more), or a rule without a
command. The line has no effect. Compare the file with the one of the pipeline.

## Jobs that fail

*`Requested node configuration is not available`*

A resource set asks for more than a node of its partition has, or for local disk (`--gres=nvme`) on a partition
without it. `python tests/resources/check_resource_sets.py config/config.yaml config/escalation.yaml` checks the sets
of a project against the limits of CSC's Roihu. A project that was set up for Puhti has sets that don't fit Roihu.

*Out of memory, or out of time*

A failed job is submitted again with the next resource set of its line in `config/escalation.yaml`, so most of these
solve themselves. If the last set wasn't enough either, add a bigger one to the line and start the pipeline again.
More memory doesn't help against a time limit: only `longrun` and `highmem_longrun` have more time. The report of the
module suggests lines from what the jobs really used.

*`No space left on device`*

- `/dev/shm` is memory, and shared by all jobs on a node. Kraken2, DIAMOND and eggNOG copy their database there if
  it fits. A job only uses a folder of its own there and removes it however it ends, but a node can still be full
  from other jobs. Set `kraken2_shm`, `diamond_shm` or `eggnog_shm` to `"False"` in `config/config.yaml` and the copy
  goes to the local disk, or `copy_dbs: "False"` and the database is read where it is.
- The local disk of a job is `$TMPDIR`. The container has to see it too, so the folder it is in has to be among the
  bound folders (`-B`) of the run script.
- Your quota: `csc-workspaces` on CSC's systems.

*An assembly without bins, or a sample with very few reads*

This is no error. The binners, MAGScoT, Binette, Bakta, DRAM and Proteinortho write an empty result with a `WARNING` in their
log, and the run goes on, so one poor sample doesn't stop the others. Search the logs for `WARNING` to see where it
happened. A damaged or cut-off file still stops the run.

*A job has failed, and the next start doesn't run it again*

Snakemake 9 records a job that failed as if it had finished: the checksums of its inputs under 1 MB, its settings and
its command. Then it removes the results of that job. If the steps after it have results from an earlier run, Snakemake
finds no reason at the next start to run the job again. It says "Nothing to be done", or it runs other jobs and leaves
this one out, and the results after it stay the old ones. This concerns a project that runs again after a change, such
as a new value in `config/config.yaml` or an update of the pipeline, and not its first run.

So after a run that ended with a failed job, look at the list of jobs of the next start, which `-n` prints without
starting anything: the rule that failed has to be in it. If it is missing, start it with `--forcerun`, and the steps
after it run again too:

```bash
bash run_Snakebite-Holoruminant-MetaG.sh <target> --forcerun <rule>
```

This runs the rule for all samples. For one sample, give the result that the failed job should have written in place
of the rule. Snakemake names it under `output:` where it reports the failed job.

The profiles of the pipeline set `max-checksum-file-size: 0` since version 0.7.1, which solves one of these cases.
Snakemake then decides by the times of the files alone whether an input is new, so it sees an input that changed, such
as a small table that an earlier step made new. A project that was set up before needs that line in its own
`config/profiles/<cluster>/config.yaml`, and the line needs Snakemake 9.0 or newer. A changed setting, a changed
command and an input that became empty are still overlooked, so look at the list of jobs also with that line.

## After an update of the pipeline

*Snakemake wants to run finished rules again*

A rule whose command, settings or container changed runs again, also when its results are there. `CHANGELOG` lists
the rules that each version changed. If the old results are good enough for your project, start the pipeline with
`--rerun-triggers mtime`: then only missing results, and results older than their inputs, are made.

*`LockException`, `IncompleteFilesException`*

An earlier Snakemake was stopped. `--unlock` removes the lock, and `--rerun-incomplete` makes the results of
interrupted jobs again.
