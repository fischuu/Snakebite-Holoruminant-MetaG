# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

A Snakemake pipeline (started from a fork of https://github.com/3d-omics/mg_assembly/, since largely
re-implemented and extended for the Holoruminant project, see "Provenance and acknowledgements" in
README.md) for shotgun metagenomics: read QC/host decontamination, read-based taxonomic/
functional annotation, assembly, binning into MAGs, and MAG/contig annotation and quantification. It
runs on HPC (SLURM) with all tools delivered as Singularity/Apptainer containers. There are no conda
environments: the images in `config/.docker.yml` are the only way a tool gets into a job.

## Part of Snakepit

This repository is one part of Snakepit: the Snakebite pipelines, Snakekeeper, Snakenest and the website snakep.it. A change here can need
changes in the others. The guidelines for all parts are in the repository `Snakebite-standard`, which belongs next to this one:

| In `../Snakebite-standard/` | Is |
|---|---|
| `CHANGE_MAP.md` | What else changes when something changes. Read it before you change something that others could notice |
| `skill/references/` | The written rules of the pipelines: layout, rules, configuration, checks |
| `python3 check.py --fast` | Looks whether all parts still fit together. Run it after such a change |
| `python3 sync.py` | Carries code that the pipelines share, with Snakebite-Holoruminant-MetaG as the reference. Don't copy it by hand |

If it isn't there, clone it next to this repository. If you have no access to it, say in the description of your change which shared files you touched.

## The book

`book/` holds the handbook of this pipeline (Markdown chapters, PDF, examples), and it is a living document: **any change to
`workflow/` or `config/` has to update the book too.** Update the affected tool and module chapters, then run
`python3 book/tools/rule_reference.py`, `python3 book/tools/check_sync.py` and `python3 book/tools/check_transcripts.py`, and rebuild
the PDF with `bash book/build.sh`. If an image in `config/.docker.yml` changed, run `book/tools/container_versions.sh` and `book/tools/versions_table.py`.
After changing a rule that the real run covers, compare a project with `python3 tests/real_tools/check_results.py <project>`. Terminal output in a chapter must come from a real run: see `book/README.md`.

## Running the pipeline

There is no build step, and `.github/workflows/linters.yml` only runs `snakefmt` via super-linter. Development happens by editing
`.smk` rule files and dry-running Snakemake.

**Every function has a test.** After changing or adding one, run `python3 tests/functions/run.py --prove` (needs pandas) and
`Rscript tests/functions/run.R --prove`, and see `tests/functions/README.md` for how to write a test. The other tests are in `tests/README.md`.

The pipeline is invoked through the wrapper script, never by calling `snakemake` directly in normal use:

```bash
bash run_Snakebite-Holoruminant-MetaG.sh <module_or_rule> [snakemake args...]

# dry run (always do this first when editing rules)
bash run_Snakebite-Holoruminant-MetaG.sh <module_or_rule> -np
```

The wrapper (`run_Snakebite-Holoruminant-MetaG.sh`) hardcodes `projectFolder` and `configFile` paths at
the top, reads `pipeline_folder`/`metaspades_slots` out of the project's `config/config.yaml`, and calls
`snakemake` with `--use-singularity`, a SLURM `--profile`, and `--restart-times 0 --retries 0` (retry/
escalation is instead handled per-rule, see "Resource escalation" below). This is a *project* wrapper —
each deployment (e.g. a specific HPC project folder) has its own copy with its own paths, so don't assume
the one in this repo checkout is what actually runs in production.

Modules (top-level rules in `rule all`): `reads`, `reference`, `preprocess`, `read_annotate`, `assemble`,
`mag_annotate`, `contig_annotate`, `quantify`. The `eukaryote` module exists but is deliberately left out
of `rule all` (opt-in, see "Eukaryote module" below). Each module can be run as a whole or as a single tool
within it using `<module>__<tool>` naming, e.g.:

```bash
bash run_Snakebite-Holoruminant-MetaG.sh read_annotate__kraken2
bash run_Snakebite-Holoruminant-MetaG.sh assemble__metaspades
bash run_Snakebite-Holoruminant-MetaG.sh mag_annotate__gtdbtk
```

Running a submodule automatically triggers its upstream dependencies. A module's target also makes its report as the
last job, and `report_<module>` asks for only that, see "Reports" below.

Formatting: `snakefmt` (config in `.github/linters/.snakefmt.toml`, which sets `skip_string_normalization
= true` for the underlying black formatter) is what CI lints with. It checks the Snakemake files a pull
request changes, using snakefmt 0.8.0 with black 22.12.0 (pinned by super-linter v4.10.0), so format with
those versions.

### Debug messages

`PIPELINE_DEBUG=1` (unset/`0` by default), exported by the run script, turns on `[DEBUG]` messages both
while the Snakefile parses config (Python-side `debug()` in `workflow/Snakefile`) and inside every rule's
shell script (bash `debug()` function injected via `shell.prefix()` in `workflow/Snakefile`, so individual
`.smk` files just call `debug "..."` without redefining it). Regular `echo` messages in rules stay
always-on; `debug` calls are the extra, opt-in diagnostic detail. Relies on the submitting shell's
environment propagating through SLURM and into the Singularity container, which is the default here.
`shell.prefix()` replaces Snakemake's default prefix, so it has to start with `set -euo pipefail`. Without that,
a rule ignores every failing command except its last one, and no dry run can show this.

## Architecture

### Config-file driven, not code-driven

Everything a user needs to change lives in `config/`, loaded once at the top of `workflow/Snakefile`:

- `config/config.yaml` — top-level: paths to the other config files, `pipeline_folder`, temp-storage
  fallback chain (`shm_storage` → `nvme_storage` → `tmp_storage`), the `assembler` choice
  (`metaspades`/`megahit`/arbitrary name for self-provided assemblies), and `resource_sets` (named SLURM
  resource profiles: `tiny`, `small`, `medium`, `medium_nvme`, `large`, `large_nvme`, `highmem`, `longrun`,
  `highmem_longrun`, `full_node`). `tiny` is for steps that take seconds, such as the index of a FASTA file.
- `config/features.yaml` — reference host genomes (`hosts:`, order matters — each host is sequentially
  decontaminated against, see below) and database paths for every annotation tool.
- `config/params.yaml` — per-tool tuning parameters (incomplete/uncalibrated by design; extend as needed). A setting
  that changes the numbers of an analysis has a default that keeps the numbers of earlier versions, and a comment with
  the value we would recommend for a new project.
- `config/escalation.yaml` — per-rule ordered list of `resource_sets` to escalate through on retry, keyed
  by full rule name (e.g. `read_annotate__kraken2__assign: full_node`). Rules not listed default to
  `["small", "medium", "large"]` (`get_escalation_order` in `workflow/rules/helpers/__functions__.smk`). The Snakefile
  warns about a line that names no working rule (`escalation_lines_without_effect`).
- `config/samples.tsv` — sample sheet: `sample_id`, `library_id`, forward/reverse filenames+adapters, and
  `assembly_ids` (comma-separated; same `assembly_id` across samples triggers a co-assembly). Generate it
  with `workflow/scripts/createSampleSheet.sh` (commonly needs per-project edits to the filename glob).
- `config/.docker.yml` — the container images, referenced in each rule's `container:` directive. Most modules have one
  image of their own, and tools that don't fit into it have theirs (Bowtie2, CONCOCT, SemiBin2, Binette, CheckM2, DRAM, GTDB-Tk, ...).
- `config/profiles/<cluster>/config.yaml` — SLURM executor profile; copy `Roihu/` for a new cluster. The default
  `resource_sets` are for CSC's Roihu, where `--gres=nvme` exists only on hugemem, so `nvme` stays empty and the local disk
  is `$TMPDIR`. `tests/resources/check_resource_sets.py` checks them against Roihu's published limits.

`workflow/Snakefile` parses `samples.tsv` into `SAMPLE_LIBRARY`, `ASSEMBLY_LIBRARIES`, and
`ASSEMBLIES` globals used throughout the rule files, and builds `HOST_NAMES` from `features["hosts"]`.
`validate_samples()` runs first, on the raw sheet, and rejects duplicate `(sample_id, library_id)` pairs
or a FASTQ path repeated anywhere across `forward_filename`/`reverse_filename`: every per-library output
is keyed on that pair, so a duplicate would silently process only the first row's reads. It must stay
*before* the `assembly_ids` explode, after which `samples` legitimately holds one copy of each pair per
assembly; the per-library row lookups (`_reads_sample_row`, `_sample_row`) de-duplicate those copies.

### Module layout under `workflow/rules/`

Each module is a directory with:
- `__main__.smk` — `include:`s the module's rule files and defines the aggregate `rule <module>:` (and
  sometimes `<module>_extra`) whose `input:` pulls together every tool's output.
- `__functions__.smk` — module-local wildcard/lookup helper functions used by that module's rules.
- one `.smk` file per tool (e.g. `kraken2.smk`, `magscot.smk`), each `include:`d from `__main__.smk`.

`workflow/Snakefile` includes modules in pipeline order: `helpers` → `reads` → `reference` → `preprocess`
→ `read_annotate` → `assemble` → `quantify` → `mag_annotate` → `contig_annotate` → `eukaryote` → `report`, plus
`devel/throw_error.smk` (a synthetic `test_error` rule for exercising the escalation/retry machinery, which only exists with
`test_error: "True"` in `config.yaml`).

`workflow/rules/folders.smk` centralizes every output-path constant (`FASTP`, `KRAKEN2`, `MAGSCOT`, etc.,
all `pathlib.Path` objects under `results/<module>/...`) — check here first when tracing where a rule's
output goes or when wiring a new rule into an existing module.

### Resource escalation (retry-with-bigger-resources)

Every rule with a command uses `esc(key, rule_name)` / `esc_val(key, rule_name)` (from
`workflow/rules/helpers/__functions__.smk`) instead of hardcoding `resources:`/`threads:`. The one exception is
`reads__link__run`, which only makes links: it is a `localrules:` rule, so it runs where Snakemake runs, not as a SLURM job. `esc` returns a
lambda keyed on the current retry `attempt`: it looks up `rule_name` in `escalation.yaml` to get an
ordered list of resource-set names, then indexes into that list by `attempt` (clamped to the last entry).
Retries are set in one place only, the loop at the bottom of `workflow/Snakefile`: one attempt per resource
set, so a rule with a single entry isn't retried. In `config/escalation.yaml` every working rule has at least two
sets, except Kraken2 (a whole node already; with `read_annotate: kraken2: batches` above 1, each batch is a rule `read_annotate__kraken2__assign__batch<N>` made in a `for` loop, and takes the line of `read_annotate__kraken2__assign`). Four SAMtools index rules start with `tiny`. The start stops if a line names a set
that `resource_sets` doesn't have (`missing_resource_sets`), as the first job of that rule would fail otherwise. Don't put `retries:` on a rule. A SLURM job runs its own
Snakemake on the same Snakefile, and with a rule-level `retries:` that inner Snakemake reruns a failed
command inside the same job, with the numbers of a resource set the job doesn't have. That's why the loop
sets `restart_times` to 0 when `workflow.remote_exec` is true. `tests/escalation/run_test.sh` tests this on
real SLURM. When adding a new rule, follow the existing pattern: `threads: esc("cpus", "<rule_name>")`,
`resources: runtime=esc("runtime", ...), mem_mb=esc("mem_mb", ...), ..., attempt=esc("attempt", ...)`, and
add an entry to `escalation.yaml` if it needs something else than the default 3-tier escalation (or a
single-entry line to disable retries).

### Host decontamination chain

`HOST_NAMES` (from `features.yaml["hosts"]`, order-preserving) drives sequential decontamination in
`preprocess`: reads are mapped against each host genome in order, and each step's "non-host" output feeds
the next host's input (`reads_for_host_mapping` in
`workflow/rules/preprocess/__functions__.smk`). The final non-host reads (after the last host in
`HOST_NAMES`, or straight from `fastp` if `HOST_NAMES` is empty) are what downstream modules
(`read_annotate`, `assemble`, `quantify`) consume — see `reads_after_last_host`. Reordering
`features.yaml["hosts"]` changes which contamination levels are attributable at each stage.
`preprocess__bowtie2__map` does a whole step in one stream: bowtie2 `--reorder` → `tee` into named pipes for `samtools stats`,
`flagstats` and an `awk` count per host sequence → `samtools view -f 12 | samtools fastq`. There is no CRAM of the host
mapping since 0.9; the old chain (sorted CRAM, then stats/extract jobs) gave the same read pairs and numbers.

### Fast storage, temporary folders and what happens when a job ends

The shell functions for this are in `shell.prefix()` of `workflow/Snakefile`, so every rule has them and no rule
writes its own `trap`:

- `job_tmp <variable> <mktemp template>` makes a folder of the job's own and puts its path into the variable. The folder
  is removed however the job ends.
- `stage_database <variable> <name> <file or folder> <fast folder> <local folder> <attempt> <last attempt> [<files>]`
  copies a database into a folder of the job's own on the fast storage (`FAST_STORAGE`, from `shm_storage` →
  `nvme_storage` → `tmp_storage`) or the local disk (`LOCAL_STORAGE`), if it fits, and puts the place to read it from
  into the variable. Without room, only the last attempt reads the database where it is. Kraken2 and DIAMOND use it,
  controlled by `kraken2_shm`/`diamond_shm` and `copy_dbs` in `config.yaml`.
- `at_exit` is the one EXIT trap. It calls `before_exit <status>` if the rule has defined that function, keeps the log
  of a failed attempt, and removes the folders of `job_tmp`. A rule with a clean-up of its own (HUMAnN, eggNOG on the
  contigs, which shares one copy of its database between the chunk jobs of a node) defines `before_exit() { ... }`
  (with doubled braces, as everywhere in a rule's command) and never sets a trap, as that would replace `at_exit`.

`switch(value, name)` in `helpers/__functions__.smk` reads a True/False setting of `config.yaml` and stops for anything
else. `tests/shell_prefix/run_test.sh` and `tests/diamond_staging/run_test.sh` test these functions with the real
rules and stand-ins for the tools.

### Logs

`exec > {log} 2>&1` is the first line of a command (`exec 2> {log}` if the rule writes its result to stdout), then
`debug "..."`. Long jobs write to `{log}.try{resources.attempt}` and move it to `{log}` at the end, so the log of each
attempt is kept. Bakta writes a log of its own to `<output>/<prefix>.log` and overwrites what is there, so the logs of
the two Bakta rules are named `*.run.log`.

### Self-provided assemblies

`config["assembler"]` is normally `"metaspades"` or `"megahit"`, but any other string is treated as a
user-provided assembly source: the pipeline expects gzipped FASTAs at
`results/assemble/<assembler>/<assembly_id>.fa.gz` with contig headers following the
`{assembly_name}:bin_NA@contig_00000000`-style convention produced by the embedded assemblers (a
non-conforming naming scheme has caused unexpected behavior). Use
`workflow/scripts/rename_provided_assemblies.py` to reheader externally-produced assemblies.

### Binners and refiner

CONCOCT, MaxBin2 and MetaBAT2 always run, and SemiBin2 unless `assemble: semibin2: run` is `"False"` in `params.yaml`. It is on by default although it changes the bins
of older projects, as an exception from the rule for new settings. `refiner`
in `config.yaml` is `"magscot"` (default) or `"binette"`, and `REFINED_BINS` (`assemble/__functions__.smk`) is the path of the refined bins
that dRep and `mag_annotate` take, whichever tool made them: use it, not `MAGSCOT`. Both refiners take the same table of bins
(`refiner_bin_table`) and the proteins of `assemble__magscot__prodigal`. SemiBin2's bins get into the table in a rule of their own
(`assemble__magscot__add_semibin2`), so that `assemble__magscot__merge_contig_to_bin` keeps its command, and a project that switches SemiBin2 off runs nothing again.

### Eukaryote module

`eukaryote` labels each assembly's contigs as eukaryotic/prokaryotic with Tiara, 4CAC and REMAG (one
`results/eukaryote/<tool>/<assembly_id>.tsv` per tool, keyed on the pipeline's contig ids) and bins the
eukaryotic contigs with REMAG. MAGScoT scores bins with bacterial/archaeal markers only (threshold 0.5),
and Binette with CheckM2, which is also made for prokaryotes, so eukaryotic bins from the `assemble` binners don't survive them; REMAG's bins are the eukaryotic route.
Non-obvious parts:
- 4CAC needs the metaSPAdes assembly graph, so it only runs for `assembler: metaspades`
  (`FOURCAC_SUPPORTED`). `eukaryote__4cac__extract_graph` pulls `contigs.fasta`/`contigs.paths`/the GFA out
  of the metaSPAdes tarball and hands them to 4CAC *as* `scaffolds.fasta`/`scaffolds.paths` (same format),
  so 4CAC classifies the contigs the pipeline uses. `workflow/scripts/fourcac_to_contig_ids.py` maps the
  `NODE_*` names back by repeating the metaspades rule's renaming (record order in `contigs.fasta`) — if
  that renaming ever changes, change the script with it.
- REMAG names its files after the input (`<assembly_id>.fa_*`). `eukaryote__remag__filter` clears and
  fills `results/eukaryote/remag/<assembly_id>/`; `eukaryote__remag__bin` resumes in that same folder
  (REMAG reuses its filtered FASTA there, and refuses if `--min-contig-length` differs, hence one shared
  `min_contig_length` param). REMAG silently keeps all contigs if its classifier fails to load; the filter
  rule turns that log line into a failure. Binning is skipped (empty outputs) when the eukaryotic contigs
  total less than `min_bin_size`.
- Containers: Tiara and REMAG are pinned biocontainers; 4CAC has no package, `docker["4cac"]` is a
  third-party image with the repo at `/pkg/4CAC` (`params["eukaryote"]["4cac"]["install_dir"]`).

### Checksums of the results

`workflow/scripts/result_checksums.py` writes `results/<module>/<tool>.md5` (md5sum's format) next to each tool folder. The
last part of `workflow/Snakefile` wraps every rule's `run_func`, so the md5 of a job's outputs is computed in its SLURM job,
outside the container, and `onsuccess`/`onerror` merge the per-job files in `results/.checksums/` on the main process. Don't
move this into the shell commands or params: those are rerun triggers, so every existing project would run everything again.
`run_func` is a Snakemake internal, so after a Snakemake update run `tests/result_checksums/run_test.sh`.

### Version string

The pipeline version shown in logs/reports is parsed out of the `CHANGELOG` file at Snakemake startup
(`get_version_from_changelog()` in `workflow/Snakefile`, matching `Version X.Y.*:` and a leading patch
number) — bump `CHANGELOG`, not a separate version constant, when releasing.

### Demo

`demo/` has the demos of the pipeline: fixed public datasets that go through all of it, each in a folder of its own. `demo/rumen/` is three
cow rumen metagenomes, the samples of the book's tutorial, and `demo/kombucha/` six kombucha metagenomes with many reads of a yeast and no
host. In such a folder, `files.tsv` has the files with their addresses and checksums, `samples.tsv` the sample sheet, an optional
`settings.tsv` the settings that differ from `config/`, `runs.tsv` what can be run (the first one is the default), `databases.tsv` the
databases that each run needs, and `README.md` what the data are and how to cite them. `demo/README.md` lists the demos.
`workflow/scripts/setup_demo.py --demo <name>` makes a project from one on a login node, and downloads its databases with `--databases`. It
is no rule, as compute nodes may have no network. Snakekeeper's button "Demo" calls it and reads its `--json`, so a change of its options or
output needs one there too. A tool with a new database gets it into `databases.tsv`, or its rule isn't in the run `core`. The script and `tests/functions/test_demo.py` are the same in all pipelines. If a setting or a column of the sample sheet gets
another name, change the demos too: the test sets up a project with each. The demos of Snakebite-MetaFungi work on the finished projects of
these two, so change them as well when a demo here gets another name or other samples.

### Description

`docs/pipeline.yaml` says what the pipeline and each module are for, and http://snakep.it is made from it. Change it when a module
is added, a result moves or the tests get further. Versions and tools aren't in it, they are read from `CHANGELOG`,
`report_tools.tsv` and `tool_versions.tsv`. Its text is public.

## Reports

`workflow/rules/report/<module>.smk` runs `workflow/scripts/R/render_report.R`, which renders
`workflow/scripts/R/<module>.Rmd`. The shared parts are in `report_helpers.R`: tables, figures, data volume, requested
and used resources, and suggestions for `config/escalation.yaml`. Every chunk has `results="asis"`, every part of a report
is inside `section()`, which turns an error into a sentence, the first chunk reads each tool's output through
`load_tool()`, which does the same, and all tables go through `show_table()`, which also writes them to
`Rreports/<module>/tables/`.

- **If a rule's output changes, change the report's parser too**, and `tests/reports/`. Run
  `tests/reports/run_test.sh`, which renders all reports in the container without network, as on a compute node.
- **LaTeX in the container is minimal, and it can't download packages on a compute node.** There is no `booktabs`,
  `float`, `caption` or `xurl`, and `xelatex` lacks `unicode-math`. So the reports use `pdflatex`, write tables and figures
  as non-floating blocks, and replace characters that `pdflatex` has no glyph for. `LOCAL_R=1` with a full LaTeX hides
  such problems, so test in the container before a commit.
- **In dplyr, `summarise()` and `transmute()` see earlier results under the same name.** `summarise(hits = sum(hits),
  genes = sum(hits > 0))` gives a wrong number of genes, silently. Tests with several jobs or libraries catch this.
- **A module's target lists its report's PDF.** So `report__<module>` takes the module's input through `module_results()`,
  which leaves out that PDF. Without this, they'd wait for each other. `tests/reports/check_module_targets.py` checks all
  targets in a dry run. A new module needs both.
- **Don't name a Python variable `report`** in a Snakemake file. Snakemake takes `report` at the start of a line as its
  keyword, even inside a function, and stops with `Colon expected after keyword report`.
- A new rule needs no change for its resources to appear: `report_rule_table()` in `rules/report/__functions__.smk`
  passes the rules with a benchmark from the workflow.
- `workflow/scripts/R/report_tools.tsv` has the tool, container key, purpose and reference for the tables of tools. Tool
  versions come from `workflow/scripts/R/tool_versions.tsv`.
