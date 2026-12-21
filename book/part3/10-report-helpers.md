# Modules `report` and `helpers` {#sec-module-report}

The last two groups of rules are different from the others. They don't add a scientific step: `report` summarizes, and `helpers` does small jobs for the other modules.

## The module `report`

Each module has one report, a PDF in the folder `Rreports/` that you can use as a basis for a paper and to plan the next run. The rule `all` makes the first eight reports of this table at the end of a run. You can also make one on its own:

```bash
bash run_Snakebite-Holoruminant-MetaG.sh report_preprocess
```

Running a module, such as `reads`, also makes its report, as its last job. A single tool's target, such as `read_annotate__kraken2`, doesn't.

**Careful:** a report asks for all results of its module, so calling it starts that module if it hasn't finished.

| Rule doing the work | Short target | Report on |
|------|------|------|
| `report__reads` | `report_reads` | Samples, reads per sample, read quality |
| `report__reference` | `report_reference` | Host genomes and the project's databases |
| `report__preprocess` | `report_preprocess` | Trimming, host removal, what happened to the reads |
| `report__read_annotate` | `report_read_annotate` | Taxonomy and function from the reads |
| `report__assemble` | `report_assemble` | Assembly, binning, the genome catalogue |
| `report__quantify` | `report_quantify` | Abundance of genomes and contigs |
| `report__mag_annotate` | `report_mag_annotate` | Quality, taxonomy and annotation of the genomes |
| `report__contig_annotate` | `report_contig_annotate` | Genes and annotation of the contigs |
| `report__eukaryote` | `report_eukaryote` | Eukaryotic contigs and bins. The module is optional, so `all` and `report` leave this out |

The target `report` asks for all of them, except the last.

A module's target and its report depend on each other in a way that needs some care. The target `reads` lists `Rreports/reads.pdf`, and the rule `report__reads` needs all of the module's results. If that rule simply took `rules.reads.input`, the PDF would be among its own inputs, and Snakemake would stop because of the loop. So it takes `module_results(rules.reads, "reads")`, a small function in `rules/report/__functions__.smk` that leaves out the PDF. The test `tests/reports/check_module_targets.py` runs each target as a dry run, and it checks that each one makes its own report and no other.

There was also a small trap while writing that function, and it's good to know. Snakemake reads `report` at the start of a line as its own keyword, even inside a Python function. So a variable with this name stops the whole workflow, with `Colon expected after keyword report`, in a line that looks perfectly fine.

### What a report has

Every report has these parts:

1. **Results in brief**: the main numbers in sentences, with warnings, for example about a library with far fewer reads than the others.
2. **The results of each tool**: tables and figures. A tool without output gets a sentence saying so.
3. **Methods text**: a paragraph with tools, versions and the settings of this project, to adapt for a paper.
4. **How much data this module wrote, and where**: per folder and file type, and the largest files.
5. **Resources**: requested and used, with suggestions for the next run. The next section explains these.
6. **Tools, versions and references**.

Next to `Rreports/<module>.pdf`, the folder `Rreports/<module>/` has all tables in `tables/` as TSV files with unrounded numbers, all figures in `figures/` as PDF and PNG, and the suggestions in `escalation_suggestions.yaml`.

### Requested and used resources

*Requested* comes from Snakemake's logs. `.snakemake/log/` has a block for each job, with its rule, benchmark file and resources, including the attempt. For a job whose log is gone, the report takes the first resource set of the rule in `config/escalation.yaml`, and it says so. *Used* comes from the job's benchmark file, which @sec-pipeline-patterns describes.

From these, the report compares the highest memory, the longest run time and the most cores of any job of a rule with the sets in `config/config.yaml`. With a margin of 30% on memory and 50% on run time, each rule gets one of these results:

| Result | Meaning |
|--------|---------|
| `start higher` | Jobs failed on the first set and finished on a later one. Starting there saves the failed attempts |
| `raise` | A job used 85% or more of its memory or its run time |
| `reduce` | A smaller set would be enough. The former sets stay in the line as a fallback, so a suggestion that is too low costs one failed attempt, not the run |
| `keep` | The set fits |
| `not measured` | The benchmark has no memory, so nothing can be said |

Two kinds of rules keep something even if they used little. A rule that stages a database in `/dev/shm` keeps its memory: the cluster counts those files against the job, and the benchmark doesn't see them, as they belong to no process. A rule on a set with local disk keeps that disk.

If no set fits well, the report says what size of a new set would. The lines to copy to `config/escalation.yaml` are in `Rreports/<module>/escalation_suggestions.yaml`.

**The suggestions hold for data like this run's.** A test on a subset says little about the memory that an assembler needs for the full data.

### How the reports work

Each rule runs `workflow/scripts/R/render_report.R`, which renders `workflow/scripts/R/<module>.Rmd`, with the shared parts in `report_helpers.R`:

```bash
Rscript {params.script} module=reads project={params.project_folder} \
    pipeline={params.pipeline_folder} features={params.features} samples={params.sample_file} \
    output={output.pdf} version={params.version} snakemake={params.snakemake_version} \
    rules={params.rule_table:q}
```

`rules` is a list of the module's rules with their benchmark patterns, which `report_rule_table()` takes from the workflow itself. So a new rule's resources appear without a change to the report. Snakemake adds the constraints of the wildcards to the patterns, such as `{marker_set,pfam|tigr}`, and the function takes them out, because the `|` also separates the columns of this list. The generic helper rules, such as `helpers__fastqc`, count for the module in whose folder their files are.

A report must not fail at the end of a long run because a tool wrote something unexpected. So every part runs in `section()`, which turns an error into a sentence in the PDF and a line in `Rreports/<module>/section_errors.txt`. The first chunk of a report runs outside any section, and it reads the output of all the tools, so an unexpected file there would stop the whole report. This happened on the first real output of sylph. That's why this chunk reads each tool through `load_tool("sylph", ...)`, which does the same, and `no_output()` then says that the file couldn't be read, and not that it's missing.

The container is `rocker/verse`, with the key `report`. Its LaTeX is small, and it can't download what's missing on a compute node without network. This is why a report uses `pdflatex` and only a few LaTeX packages. `tests/reports/run_test.sh` renders all reports without network, and that's the test to run after any change, since a computer with a full LaTeX hides such problems.

## The module `helpers` {#sec-module-helpers}

These are generic rules. Their output patterns have only one wildcard, `{prefix}`, and so they match any file with the right ending, wherever it is. A rule anywhere in the pipeline can ask for `something.cram.crai`, and `helpers__samtools__index_cram` will make it, as @sec-wildcards explains. So they are never called directly, and there's no target for this module.

| Rule | Makes | From | Runs |
|------|-------|------|------|
| `helpers__fastqc` | `{prefix}_fastqc.html`, `.zip` | `{prefix}.fq.gz` | `fastqc` |
| `helpers__samtools__index_bam` | `{prefix}.bam.bai` | `{prefix}.bam` | `samtools index` |
| `helpers__samtools__index_cram` | `{prefix}.cram.crai` | `{prefix}.cram` | `samtools index` |
| `helpers__samtools__faidx_fa` | `{prefix}.fa.fai` | `{prefix}.fa` | `samtools faidx` |
| `helpers__samtools__faidx_fagz` | `{prefix}.fa.gz.fai`, `.gzi` | `{prefix}.fa.gz` | `samtools faidx` |
| `helpers__samtools__idxstats_cram` | `{prefix}.idxstats.tsv` | `{prefix}.cram` | `samtools idxstats` |
| `helpers__samtools__flagstats_cram` | `{prefix}.flagstats.txt` | `{prefix}.cram` | `samtools flagstats` |

Having these in one place avoids writing the same rule many times. There's one thing to note. `helpers__samtools__faidx_fagz` only works on a file made with `bgzip`, not with plain `gzip`, and this is why host genomes get recompressed first.

The helper functions of Part I, `get_resources`, `esc`, `esc_val` and `get_escalation_order`, are in the same folder. @sec-pipeline-patterns explains them.

## Checksums of the results {#sec-result-checksums}

Results get copied and moved: to a project folder that isn't cleaned, to a colleague, to an archive. A transfer that stopped halfway leaves missing or cut-off files, and nothing tells you. So the pipeline writes the md5 of its results while they are known to be correct.

This isn't a rule. When a job has finished, the same SLURM job computes the md5 of its output files, outside of the container. At the end of the run, also of a failed one, they go into one list per tool folder, next to that folder: `results/mag_annotate/gtdbtk/` has the list `results/mag_annotate/gtdbtk.md5`, and `Rreports/` has `Rreports.md5`. Copy the list together with its folder, or copy the whole module.

To check a copy, name its folders. This needs only Python, so you can take the script along to another computer:

```bash
python3 $PIPELINEFOLDER/workflow/scripts/result_checksums.py check /archive/my_project/mag_annotate
```

It says for each folder whether it's correct, and lists missing, changed and unreadable files. Without a folder, it checks `results/` and `Rreports/` in the current project. The lists have the format of `md5sum`, so this works as well, without the pipeline:

```bash
cd /archive/my_project/mag_annotate && md5sum -c --quiet *.md5
```

**Results of older runs** have no checksums yet, and the pipeline doesn't run anything again to get them. Add them by hand, as a job, since this reads all the files. This also adds files that a tool left in its folder but that no rule names as output. It takes the files as they are now, so do it before a transfer, not after:

```bash
sbatch --account=<project> --partition=small --time=12:00:00 --cpus-per-task=16 --mem=8G \
    --wrap "python3 $PIPELINEFOLDER/workflow/scripts/result_checksums.py make results Rreports --jobs 16"
```

What to know about it:

- **Not listed:** logs and benchmarks, since a repeated run changes them, temporary files, and links. `results/reads/` has links to your raw reads, so check those with the list of your sequencing provider.
- **Time:** a thread reads about 500 MB per second, so a file of 100 GB takes about 3 minutes. A job computes several files at the same time if it has several threads. If less than 2 minutes of the job's time are left, it stops computing, so the checksums can't cost you a result. A warning at the end of the run then names the rule, and `make` adds what's missing.
- **A failed or changed result:** when a job runs again, its entries are replaced. When it fails, Snakemake deletes its results, and `check` reports them as missing.
- **A run that was killed:** its finished jobs have their checksums in `results/.checksums/`. The next run puts them into the lists, or you do with `result_checksums.py collect`.
- **Switching it off:** set `result_checksums: "False"` in `config/config.yaml`.

The last loop of `workflow/Snakefile` adds this to all rules, so a new rule needs nothing for it. It's on purpose not in the shell commands. Snakemake compares these with the ones of the last run, so with a changed command, every existing project would run everything again.

## The rule `test_error` {#sec-test-error}

`workflow/rules/devel/throw_error.smk` has one rule, `test_error`, for testing the resource escalation by hand. Its first attempt fails after 20 seconds, and the next one, with the next resource set, finishes and writes `done.txt` and `log_file.txt` into the project folder. You don't need it for an analysis, and no target asks for it. Since version 0.8 the rule only exists with `test_error: "True"` in `config/config.yaml`, so that it doesn't show up in the list of rules of a normal project. `tests/escalation/` has replaced it for regular checks.
