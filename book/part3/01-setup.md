# Setting up a project {#sec-setup}

Part I showed how a Snakemake pipeline is built. From this chapter on we look at this one. Before any module can run, a project needs its reads, its
databases and its configuration. This chapter goes through all of that, file by file.

## Two folders

The pipeline separates two things, and it helps to keep them apart in your head.

The **pipeline folder** is a clone of the repository. It holds `workflow/`, the rules and scripts. You don't change anything here during an analysis,
and several projects can use the same clone. `pipeline_folder` in the configuration points to it.

The **project folder** is where one analysis lives, usually on scratch space. You start Snakemake here, and all paths in the configuration are relative
to it. After a run it looks like this:

```
Snakebite_project/
├── config/          your own copy of the configuration
├── reads/           the raw FASTQ files, or a link to them
├── resources/       databases and reference genomes, or a link to them
├── docker_images/   the containers, which Snakemake downloads on the first run
├── results/         everything the pipeline writes
├── tmp/             temporary files, bound to /tmp in the containers
├── .snakemake/      Snakemake's bookkeeping and job logs
└── run_Snakebite-Holoruminant-MetaG.sh
```

Because the configuration is copied into the project, you can read it years later and see how that analysis was run. Copy it again for each new project,
with `cp -r $PIPELINEFOLDER/config $PROJECTFOLDER`. This copies the hidden `.docker.yml` too.

## Getting the databases

The databases and reference genomes are prepared on a public server, and `docs/02-Installation.md` lists the commands. Plan for about 3 TB and up to
three days. Unpacking is much quicker on a fast local disk, if you have one.

One command gets them all:

```bash
cd $PROJECTFOLDER
python3 $PIPELINEFOLDER/resources/checksums/get_resources.py --jobs 4      # as a job, or on the login node with --jobs 1
```

It reads each download once, as a stream. `tar` unpacks that stream into `resources/`, and the md5 of the download and of every file in it is computed
on the way. Then every unpacked file is read from the disk and compared, so a download only counts when the files on the disk are those of the
archive. What has passed is noted in `resources/downloads_checked.tsv`, and a second start leaves it out: after an interruption, start it again. A
download that is there but isn't noted is downloaded again. To replace resources that you no longer trust, unpack into a new folder with
`--resources`, and switch to it when everything has passed.

They are the same for every project, so download them once and link them:

```bash
cd $PROJECTFOLDER
ln -s /scratch/project_XXXXXXX/RESOURCES/resources .
```

The link must point to a place that the containers can see, which @sec-containers explains. If the target isn't bound into the container, the tools
report that a database file doesn't exist, although you can see it from the login node. This is one of the most common first errors.

### Checking the databases {#sec-check-databases}

A copy or move that stopped halfway leaves missing, empty or cut-off files, and the tools often only fail on them much later. So after copying,
moving or unpacking, check the resources against the official downloads:

```bash
python3 $PIPELINEFOLDER/resources/checksums/check_resources.py           # minutes: every file there, readable, of the right size
python3 $PIPELINEFOLDER/resources/checksums/check_resources.py --full    # also the md5 of every file, which reads all 3 TB
```

It compares each file with the checksum lists in `resources/checksums/`, one per download. For each download, it says OK, BROKEN or NOT
INSTALLED, writes the details to `resources_check/`, and prints commands that extract only the broken files from the official archive again.
Files that no download has, such as ones a tool added, are listed as extra, without counting as an error.

Why not pack the folders again and compare the checksum of the archive? Because that checksum would differ even for perfect files: tar stores
the time, owner and permissions of each file and the order of the files, which a move changes, and gzip stores a time and depends on the
program. A list per file also says which file is broken, so that only it has to be extracted again.

`build_checksums.py` makes the lists, and `get_resources.py` writes the list of a download that has none while it unpacks it. `build_checksums.py` reads each download of `resources/checksums/downloads.tsv` from the address that users download it
from, as a stream, because kraken2's archive alone has 1 TB, and computes the md5 of the download and of every file in it. The number of files
hardly matters: for an archive of 300,000 small files, building the list took 13 seconds, the quick check 14 and the full check 55, in a
container on a laptop. With the
real data, the 3 TB are what take time. `docs/02-Installation.md` has the job scripts for Roihu, and `tests/checksums/run_test.sh` tests both
scripts, including the repair.

## The run script

`run_Snakebite-Holoruminant-MetaG.sh` is copied to the project too. @sec-pipeline-patterns explains why it exists. These are the lines you edit:

| Line | What to set |
|------|-------------|
| `projectFolder=` | The project folder |
| `Profile=` | The profile of your cluster, see below |
| `module load snakemake/9.27.1` | How Snakemake is made available on your system. On Roihu, don't use 9.14.0 to 9.14.4, which stop every SLURM job |
| `APPTAINER_TMPDIR`, `APPTAINER_CACHEDIR` | Where Apptainer unpacks images. The default in the home folder is usually too small |
| `XDG_CACHE_HOME` | Where Snakemake keeps its cache, for the same reason. Commented out by default |
| `--jobs 150` | How many jobs may be in the queue at once |
| `--singularity-args "-B ..."` | The folders the containers can see. Everything the pipeline reads must be under one of them |

A few options deserve a comment.

`--singularity-prefix $projectFolder/docker_images/` is where the images go. They take several gigabytes each, and with this setting each project
downloads its own copy. To share them between projects, point it to a common folder.

`--resources metaspades_slots=$metaspades_slots` limits how many metaSPAdes jobs run at once in the whole project. The value comes from `config.yaml`,
and @sec-module-assemble returns to it.

`--restart-times 0 --retries 0` look as if they switched off the resource escalation, but they don't. They only set the default, and the Snakefile sets
the number of attempts for every rule itself. @sec-pipeline-patterns explains this.

`--scheduler greedy` makes Snakemake use a quick way of choosing the next jobs. The default solver can take a long time with thousands of jobs.

`--latency-wait 60` gives a shared file system a minute to show a job's files on the login node.

Anything you write after the target is passed to Snakemake:

```bash
bash run_Snakebite-Holoruminant-MetaG.sh assemble__megahit -np     # a dry run with the commands
PIPELINE_DEBUG=1 bash run_Snakebite-Holoruminant-MetaG.sh reads    # with the debug messages of the rules
```

## `config/config.yaml`

This is the file that Snakemake receives with `--configfile`. It names the other files, and it holds the settings of the system.

### Paths to the other files

| Key | Default | Content |
|-----|---------|---------|
| `pipeline_folder` | a path | The clone of the repository. A trailing `/` is added if it's missing |
| `features-file` | `config/features.yaml` | Reference genomes and databases |
| `params-file` | `config/params.yaml` | Options of the tools |
| `docker-file` | `config/.docker.yml` | Which container each module uses |
| `sample-file` | `config/samples.tsv` | The samples |
| `dram-config` | `config/dram_config.txt` | Paths for DRAM, see @sec-tool-dram |
| `phylophlan-config` | `config/phylophlan/supertree_aa.cfg` | No rule reads this key at the moment |
| `proteinortho-config` | `config/proteinortho_config.txt` | No rule reads this key at the moment, and the file doesn't exist in `config/` |

`config/escalation.yaml` is missing from this list because the Snakefile always reads it from that path.

### Fast storage

Some tools work on databases that are too big to read quickly over a network file system. The pipeline can copy these to a fast disk on the compute node
first. Three settings say where temporary files go:

| Key | Default | Meaning |
|-----|---------|---------|
| `tmp_storage` | `$TMPDIR` | Normal temporary files |
| `nvme_storage` | `$TMPDIR` | A fast local disk |
| `shm_storage` | `/dev/shm` | Memory used as a disk, which is the fastest |

These values are written into the shell commands, so a variable like `$TMPDIR` is only read on the compute node when the job runs. Check that the
variables exist on your cluster. These are the ones on CSC's Roihu, where `$LOCAL_SCRATCH` exists only when it's reserved on a hugemem node.

The switches say whether the fast storage is used at all:

| Key | Default | Meaning |
|-----|---------|---------|
| `copy_dbs` | `"True"` | Copy databases to the fast storage where a rule supports it |
| `kraken2_shm` | `"True"` | Kraken2 uses `/dev/shm`. With `"False"` it uses `nvme_storage` |
| `diamond_shm` | `"True"` | The same for DIAMOND |
| `eggnog_shm` | `"True"` | The same for eggNOG-mapper |

If you use `/dev/shm`, the database counts as memory of the job. On a shared node this can get in the way of other jobs, and the comment in the file warns
about this. That is why the resource set `full_node` exists. Don't rely on `/dev/shm` being large unless you have a whole node for yourself.

If a rule uses these settings, its chapter in this part says so.

### Checksums of the results

With `result_checksums: "True"`, each job computes the md5 of its results, and the lists are next to the tool folders, such as
`results/mag_annotate/gtdbtk.md5`. @sec-result-checksums explains how to check a copy with them. A `config.yaml` without this line has them on.

### A rule that fails on purpose

`test_error: "False"` is for developers. With `"True"`, the pipeline has the rule `test_error`, which fails on purpose, to try out on a cluster what
happens after an error. @sec-test-error describes it. Leave it off for an analysis.

### The assembler

```
assembler: "metaspades"
```

`metaspades` and `megahit` run these assemblers. Any other name means that you provide the assemblies yourself. Put them into
`results/assemble/<name>/<assembly_id>.fa.gz`. @sec-module-assemble describes this, including how the contigs have to be named.

Note that 4CAC, in the module `eukaryote`, needs the assembly graph of metaSPAdes and doesn't run with the other choices.

### The refiner

```
refiner: "magscot"
```

The binners each make their own set of bins, and the refiner makes one set out of all of them. `magscot` scores the bins by marker genes. `binette` judges them with CheckM2, and needs its database. Another name stops the start. @sec-module-assemble compares the two. If you change it in a project that has its MAGs already, dRep and everything after it run again.

### Limits and resource sets

`metaspades_slots: 10` is the limit mentioned above.

`resource_sets` is the list of job sizes. These are the defaults, written for CSC's Roihu, with the time limit in minutes and the memory in MB. On Roihu the local disk can't be reserved outside the hugemem partitions, so the value `nvme` is empty in all of them, and the sets with `_nvme` in their name are the same as those without. Each job gets `$TMPDIR` anyway, with 20 GiB in `small` and `longrun`, and 600 GiB in `medium`:

| Set | Minutes | MB | CPUs | Partition |
|-----|------|--------|------|-----------|
| `tiny` | 60 | 2000 | 1 | `small` |
| `small` | 300 | 16000 | 1 | `small` |
| `medium`, `medium_nvme` | 4000 | 160000 | 10 | `small` |
| `large`, `large_nvme` | 4000 | 320000 | 20 | `small` |
| `highmem` | 4000 | 1400000 | 20 | `small` |
| `longrun` | 14400 | 320000 | 20 | `longrun` |
| `highmem_longrun` | 14400 | 1400000 | 20 | `longrun` |
| `full_node` | 2160 | 740000 | 384 | `medium` |

`tiny` is for steps that take seconds, such as the index of a FASTA file, and that would otherwise wait in the queue as long as a big job. Since version 0.8 the four small index steps of SAMtools start with it, and get `small` if it isn't enough.

`tests/resources/check_resource_sets.py` checks these against Roihu's published limits. A request for more memory or disk than a node has doesn't wait in a queue, it stops at once with `Requested node configuration is not available`. A time limit beyond a partition's can be worse, as depending on the cluster's settings, the job may simply wait forever. `highmem` runs in `small`, whose largest nodes take 1500 GiB, because the memory in `hugemem` is tied to the number of cores, and `full_node` is a real whole node, which costs as much as one.

On another cluster, change the partitions first, because SLURM refuses a job for a partition that doesn't exist. The values are also generous on purpose
and not calibrated. A real run will show you how much your rules really need, because `sacct` reports it, and then you can make them smaller. Queues get
much shorter when a job asks for less.

## `config/escalation.yaml`

Each line gives a rule its resource sets, in the order they are tried:

```
assemble__concoct__run: large
eukaryote__tiara__run: medium, large
```

@sec-pipeline-patterns explains the mechanism. In short: each set gets one attempt, each attempt is a new SLURM job, and a rule that isn't listed gets
`small, medium, large`.

Since version 0.7, every rule has at least two sets, so a job that runs out of memory comes back as a bigger job without you:

| The rule starts with | and goes on with |
|----------------------|------------------|
| `small` | `medium` |
| `medium` | `large` |
| `medium_nvme` | `large_nvme` |
| `large` | `longrun`, then `highmem_longrun` |
| `large_nvme` | `highmem` |

The only exception is Kraken2, which has a whole node already. Four small index steps of SAMtools start with `tiny`, then `small`. More memory doesn't help against a time limit: `medium` and `large` have the same one, and only `longrun` and `highmem_longrun` have more. These chains are a start. The report of each module compares what the jobs used with what they got, and suggests lines for this file.

A project keeps its own copy of this file, also after an update of the pipeline. So a project that was set up before 0.7 still has the single sets, and you add the second set to a line yourself:

```
assemble__concoct__run: large, highmem
```

The start of a run warns about a line that names no rule, for example after a typo. Such a line does nothing, and the rule that was meant gets `small, medium, large`. Version 0.8 renamed some rules, so a project from before gets this warning for their old names. The CHANGELOG has a table of the old and the new names: change the names in your copy, and the lines work again.

There are two things to look out for. A failure that has nothing to do with resources, such as a wrong path, fails on every set, and you wait for every
attempt. And while you are testing, a single small set saves a lot of waiting.

## `config/features.yaml`

This file says which reference data to use. All paths are relative to the project folder.

### `hosts`

```
hosts:
  bovine: resources/reference/Bos_taurus.ARS-UCD1.3.dna.toplevel.fa.gz
  human: resources/reference/Homo_sapiens.GRCh38.dna.toplevel.fa.gz
  ...
```

The reads are decontaminated against these genomes, and **the order matters**. Each genome only gets the reads the previous one left over, as @sec-module-preprocess
shows. So if you want to know how many reads came from the human genome, a read that maps to both cow and human is counted as cow if cow is listed first. Put the
genome you care most about first.

The names you choose become folder names. Leave the section empty for samples without a host, and then the reads skip this step.

### `magscot`

Two sets of marker gene profiles for scoring bins, see @sec-tool-magscot.

### `databases`

One path per tool. Four keys take a list, and their tool then runs once per entry. Each name you give becomes a folder name in `results/`:

| Key | Entries |
|-----|---------|
| `kraken2` | `standard`, needing about 140 GB of memory. `refseq500`, commented out by default, needs about 1.4 TB |
| `diamond` | Protein databases for the reads, by default `cazy` |
| `diamond_contig_protein` | Protein databases for the contigs, by default `hyddb` |
| `hmmer` | Profile files for the contigs, by default the three hydrogenase classes `fe`, `fefe` and `nife` |

`phylophlan` is also a list, but with fixed names. `mag_annotate__phylophlan__run` uses only `sgb`, the path of the SGB database, by default
`resources/databases/phylophlan/SGB.Jun23`. No rule uses `amphora2` and `phylophlan`.

## `config/params.yaml`

The options of the tools, sorted by module. The chapter of each module in this part lists them with their meaning. Not every option of every tool is here: an
option that isn't listed is either written directly into the rule or left at the default of the tool.

## `config/.docker.yml`

This file says which container each part of the pipeline uses, like `assemble: "docker://fischuu/hrp_assemble:0.2"`. Rules refer to it as `docker["assemble"]`.
@sec-tool-versions lists what's inside. You only change this when you want to try another version of a tool. If you do, write down why.

## `config/samples.tsv`

This is the table of your samples, with one line per library and tabs between the columns:

| Column | Meaning |
|--------|---------|
| `sample_id` | The sample |
| `library_id` | The library. Use `L001`, `L002` when one sample was sequenced in several lanes |
| `forward_filename` | Path to the forward reads, relative to the project folder |
| `reverse_filename` | Path to the reverse reads |
| `forward_adapter` | Adapter sequence of the forward reads |
| `reverse_adapter` | Adapter sequence of the reverse reads |
| `assembly_ids` | Which assemblies these reads go into |

The last column decides how samples are assembled:

- Give each sample its own name, and you get one assembly per sample.
- Give several samples the same name, and you get one co-assembly of them.
- Give several names with commas, like `S1, coasm`, and the library goes into both.
- Leave it empty, and the library is processed but not assembled.

The pipeline checks this table when it starts. It refuses a sheet in which a pair of `sample_id` and `library_id` appears twice, or in which a file is listed twice. Without this check, the
reads of the second row would be ignored without a warning, because all files are named after this pair. Don't use the Illumina S-number as `library_id`, because all lanes of a sample share it.

`workflow/scripts/createSampleSheet.sh` writes a table from the read pairs in `reads/`. By default it takes files ending in `.fastq.gz` and recognises the forward and reverse markers
`_R1_`/`_R2_` (Illumina, as in `<name>_R1_001.fastq.gz`), `_R1.`/`_R2.`, `.R1.`/`.R2.` and `_1.`/`_2.` (ENA, SRA). The sample name is the part before the marker, without Illumina's
S-number and lane. Another ending is given with `-e`, such as `-e fq.gz`, and other markers with `-1` and `-2`, such as `-1 _1_subset -2 _2_subset` for the example data;
`docs/03-Setup.md` has the details. The script warns about a missing reverse file and about a sample that appears twice. `workflow/scripts/concatenateFiles.sh` joins several lanes into one file before that.

## `config/profiles/`

A profile holds the settings of a cluster, as @sec-cluster explains. The repository has `Roihu` and `Migale`. For another system, copy one to a new folder and adjust it. The file must be called `config.yaml`:

```
executor: slurm
jobs: 5
max-checksum-file-size: 0
default-resources:
    runtime: 30
    mem_mb: 16000
    cpus_per_task: 1
    slurm_partition: "small"
    slurm_account: "project_XXXXXXX"
```

`slurm_account` is the project that pays for the jobs, so change it to yours. `max-checksum-file-size: 0` makes Snakemake decide by the times of the files alone whether an input is new. Otherwise it compares checksums of files under 1 MB, and it overlooks a small input that changed once the job that read it has failed, as @sec-troubleshooting explains. The line needs Snakemake 9.0 or newer. On a system where local disk has to be requested, add `gres` here, and set `nvme` in the resource sets accordingly.

## Checking the setup

Before you start real jobs, let Snakemake tell you what it would do:

```bash
bash run_Snakebite-Holoruminant-MetaG.sh -np
```

This reads all configuration files and checks that the sample table is valid, that all rules fit together and that the input files exist. The table at the end shows how many jobs each rule would get. If the numbers look wrong, such as one assembly when you
expected three, look at `assembly_ids`.

`tests/real_run/` contains scripts that do all of this for the example data, and @sec-tutorial uses them.

## Summary

- The pipeline folder holds the code, and the project folder holds one analysis and its own copy of the configuration.
- All paths are relative to the project folder, and everything has to be visible inside the containers.
- `config.yaml` describes the system, `features.yaml` the reference data, `params.yaml` the tool options, `escalation.yaml` the job sizes and `samples.tsv` your data.
- The order of the host genomes matters.
- After copying, moving or unpacking the databases, check them with `resources/checksums/check_resources.py`.
- The resource sets are starting values. Change the partitions for your cluster, and calibrate the sizes after a first run.
