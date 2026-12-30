# Setting up the pipeline

There are a few central files that coordiante and configure the pipeline and we will go one-by-one through them.

## run_Snakebite-Holoruminant-MetaG.sh
This is the pipeline starting wrapper script. It takes care of enabling Snakemake (e.g. in case you
have it as a module on your server) and also wraps the different Snakemake options nicely. Furthermore, it
sets up the environment variables for tmp and cache folders of apptainer or singularity.
It can also can be used to prepare the rulegraph of the pipeline.

You need to enter the required values and paths according to the comments in the file. 

Pay also attention to the binding points in the snakemake call, that all required paths and entry points are
mounted to the apptainer container.

## config/config.yaml
Here are the paths to the different configuration files stored, which might not need any adjustments
from the user (e.g. for Holoruminant users). 

In addition, the specs for the resource set allocations are provided here. The defaults are currently
not calibrated and need still some closer evaluation. Adjust the values to your needs and names from
your hpc (like queue names).

Please, check also the escalation.yaml file, which organises the escalation levels for all rules.

The smallest set, `tiny` (1 hour, 2 GB, new in 0.8), is for steps that take seconds, such as the index of a FASTA file.
A project from before 0.8 has no such set, so add it to your `config.yaml` from the pipeline's, as the pipeline's
`escalation.yaml` names it.

Further settings of this file:

| Setting | What it does |
|---------|--------------|
| `features-file`, `params-file`, `docker-file`, `sample-file`, `escalation-file` | Where the other files of the configuration are, relative to the project folder. `escalation-file` is new in 0.7. A project from before has no such line, and `config/escalation.yaml` is taken then |
| `shm_storage`, `nvme_storage`, `tmp_storage` | Where a job may put temporary files and copies of databases: memory, the local disk of the node, and a folder that every node sees |
| `copy_dbs` | `"True"`: Kraken2, DIAMOND and eggNOG copy their database to fast storage first, if it fits. `"False"`: they read it where it is |
| `kraken2_shm`, `diamond_shm`, `eggnog_shm` | Whether that copy may go into memory (`shm_storage`). With `"False"` it goes to the local disk |
| `compression_level` | 1 to 9 for the compressed results (reads, assemblies, alignments, bins). 6 is the default. On 2 million read pairs, level 9 took 23 times as long as level 6 for files that were 6 % smaller, and level 1 a third of the time for files 10 % larger |
| `result_checksums` | `"True"`: every job writes the md5 of its results, see [Usage](04-Usage.md) |
| `test_error` | `"True"` adds the rule `test_error`, which fails on purpose, to try out retries on a cluster. Only for developers, new in 0.8. Without the line it is off |
| `assembler` | `metaspades`, `megahit`, or a name of your own for assemblies you provide, see below |
| `refiner` | `magscot` or `binette`: who makes one set of bins out of those of all binners. MAGScoT, the default, scores them by marker genes. Binette judges them with CheckM2 and needs its database (`checkm2` in `features.yaml`). New in 0.10. Without the line it is `magscot` |

`copy_dbs` and the three `_shm` switches are read however they are written (`"True"`, `true`, `yes`, `on`, `1`, and the
same for off). For anything else, such as a typo, the pipeline stops at the start instead of counting it as off.

### Self-provided assemblies
Starting from version 0.4.30 you can also provide already assembled genomes to the pipeline. For that,
you can choose any other name than "metaspades" or "megahit" in the `assembler`-option. Further you
would need to
create a folder in `results/assemble/<name>` where `<name>` corresponds to the same entry you picked
in the config file. For example, you created assemblies with some long-read pipeline (e.g. this one
here: https://github.com/fischuu/Snakebite-Long_metaG ) you could put into the config under assembler
`assembler: "long_reads"` and then you would prepare the folder

```
mkdir -p $PROJECTFOLDER/results/assemble/long_reads
```

Then, you can provide the assemblies as gezipped fasta files, in the format

```
{assembly_id}.fa.gz
```

where `{assembly_id}` refers to the assembly_id provided in the `sample.tsv` file.

Currently, the contig naming within the self-provided genomes is not very flexible (at least arbitrary naming
caused unexpected behaviour). For that reason, it is advisable to call the contigs like they would look like
they would come from the embedded assembler looking like this

```
>LPMS:bin_NA@contig_00000001
ATCGACTTCA....
>LPMS:bin_NA@contig_00000002
GTGTTGATCA....
>LPMS:bin_NA@contig_00000003
TAGCTACGTA...
```

meaning, it follows the naming scheme `>'assebly_name'>bin_NA@contig_00000000`.

We provide a script for renaming the header of self-provided assemblies that can be used like this

```
python ~/git/Snakebite-Holoruminant-MetaG/workflow/scripts/rename_provided_assemblies.py -i CPMS_orig.fa -a CPMS
```

where `-i` provided the original fasta file and `-a` the name of the assembly to be used. Sometimes the zipping
of the output file was very slow, so there is a also a `--no-gzip`-option so that the gzip function can be run
afterwards manually, what was much faster in test runs.


## config/escalation.yaml

In the escalation.yaml file are the different rules and their order of escalation. In case a rule
fails, the slurm executor resubmits the rule with the next resource set defined in this file. In case that
you cannot use the slurm exeutor you need to check if resubmission is possible with your choice of
executor. If this is not possible, you can shorten here the entries to single resource sets to work.

Every resource set of a rule gets one attempt, each as a new SLURM job. A rule with a single resource set isn't
retried, and a rule that isn't listed here uses `small, medium, large`.

Since version 0.7 every rule has at least two sets, so a job that fails once is tried again with more: `small, medium`,
`medium, large`, `large, longrun, highmem_longrun` and so on. The only exception is Kraken2, which has a whole node
already. More memory doesn't help against a time limit: `medium` and `large` have the same one, and only `longrun` and
`highmem_longrun` have more. The report of each module compares what the jobs used with what they got, and suggests
lines for this file.

A project keeps its own copy of this file. After an update of the pipeline, compare it with the pipeline's: the start
of a run warns about a line whose rule no longer exists, and a rule without a line gets `small, medium, large`.
Version 0.8 renamed some rules, and the CHANGELOG has a table of the old and the new names.

For test runs, it is also advisable to keep escalations on a single value to avoid wasting resources.

## config/features.yaml
Here we can adjust the reference genomes and databases that should be used from the pipeline. The
current defaults are for the Holoruminant project and have as such a very specific set of reference
genomes that are used for filtering and checking contaminations. Adjust yours in the `hosts:` section.

Take care of the order of the decontamination and bear in mind that during each step are reads filtered out for the
next phase. Hence, the order matters in case you want to analyse later the level of different contaminations!

Here, you can just use a own name, followed by colon and the path to it. Reference genomes are expected
to be gzipped.

In the `databases:` section the paths to the corresponding databases are used. The default paths meet
the folder structure you will obtain, when you download the databases from our server. The main adjustment
to do is the kraken path. Here, sub-databases can be given and the tool runs one after another the searches
against these databases. In case of kraken, we provide a small standard database as well as a rather large one
called `refseq500`. Just comment out the ones you do not want to use. For PhyloPhlAn, `sgb` is the path of the
database that the pipeline uses. The other entries of its list aren't used.

`metaphlan4_index` names the version of the MetaPhlAn database in the folder `metaphlan4`, for example
`mpa_vJun23_CHOCOPhlAnSGB_202403`. Leave it empty and MetaPhlAn takes the newest one it finds there. Set it when the
folder has several versions, or when all libraries of a project have to be profiled with the same one.


## config/profiles/
Here are the HPC profiles stored. The current default configuration is adjusted to CSC's system called Roihu
and is located in the subfolder `Roihu/` in the file `config.yaml`. For your own system, create a new
subfolder with the name of your system and copy the config file from `Roihu/` there to adjust. Please do
not rename the yaml file, it needs to be `config.yaml`. 

Here, set your typical default resources and check what requirements your generic slurm (or whatever executor
you use) command has. In essence, the `cluster-generic-submit-cmd` needs to match the requirements of your
system, e.g. the `slurm_account` option might be very specific on CSC's systems and might not be accepted
or required on your system.


## config/params.yaml
This file contains the tuning parameters of the different tools. This file is far from being complete and
is currently not calibrated. So, please check if the tools use the parameters you want them to use and add
if needed the parameters to the rule and the params file.

If you need additional parameters for your tool and you do not know how to include it, please open an issue
on the GitHub page.

Some settings change the numbers of an analysis. Their defaults give the numbers of the earlier versions of the
pipeline, so an update doesn't change the results of a project that is under way. For a new project, consider these:

| Setting | Default | To consider |
|---------|---------|-------------|
| `read_annotate: kraken2: extra` | empty | `"--confidence 0.1 --minimum-hit-groups 3"` gives fewer false species |
| `read_annotate: diamond: names` | per database | How the summary tables read the name of a hit: `families` for names like `<protein>|<family>|<family>` (CAZy, FunGene), `whole` for all others. A new database needs a line only if its names are of the first kind |
| `assemble: drep: completeness`, `contamination` | 50 and 50 | dRep's own defaults are 75 and 25, and the usual limit for a MAG of medium quality is 10 % contamination. With 50 and 50, poor genomes get into the catalogue |
| `assemble: drep: quality` | `"checkm1"` | `"checkm2"`: CheckM2 judges the bins first, the tool that judges the MAGs in `mag_annotate`, and dRep takes its numbers instead of running CheckM 1 |
| `quantify: coverm: genome` and `contig`, and `contig_annotate: coverm`: `min_read_percent_identity`, `min_read_aligned_percent`, `proper_pairs_only` | 0, 0, and `false` for the MAGs, `true` for the contigs | With 0, a read that matches at 80 % only counts as well. 95 and 75 count only reads that match well |
| `mag_annotate: bakta: meta` | `False` | `True`: the catalogue is a mixture of species, so `--meta` fits it better, and Bakta then finds genes with its model for metagenomes |

`assemble: semibin2: run` is `"True"`: SemiBin2 is the fourth binner, and gives the refiner more bins to choose from. It
takes a while, as it trains a model on each assembly. With `"False"` there are three binners, as before version 0.10. Set
this in a project that has its bins already and should keep them.

`read_annotate: kraken2: batches` splits the libraries into that many Kraken2 jobs, each on a whole node with its own copy
of the database. With 1, the default, all libraries are in one job, as before version 0.9. With more, a new sample runs
only its batch again, and a failure loses only one batch. A library's batch depends on its name only.

`quantify: coverm: <mode>: methods` lists the methods of CoverM. All methods of a mode are computed in one reading of
each alignment, and each gets its own table, `results/quantify/coverm/genome.<method>.tsv` and `contig.<method>.tsv`.
`contig_annotate: coverm` has the same settings for the contigs of every assembly, whether they are in a MAG or not. Its
tables are `results/contig_annotate/coverm/<assembly>.<method>.tsv`.
`coverage_histogram` and `metabat` can't be combined with others, so the pipeline refuses them.

## config/samples.tsv
This file contains the sample information and is required by the pipeline. 

The file has this structure

| sample_id  | library_id | forward_filename              | reverse_filename              | forward_adapter                           | reverse_adapter                           | assembly_ids |
|------------|------------|-------------------------------|-------------------------------|-------------------------------------------|-------------------------------------------|--------------|
| ERR2019410 | lib1       | reads/ERR2019410_1.fastq.gz   | reads/ERR2019410_2.fastq.gz   | AGATCGGAAGAGCACACGTCTGAACTCCAGTCA         | AGATCGGAAGAGCGTCGTGTAGGGAAAGAGTGT         | ERR2019410   |
| ERR2019412 | lib1       | reads/ERR2019412_1.fastq.gz   | reads/ERR2019412_2.fastq.gz   | AGATCGGAAGAGCACACGTCTGAACTCCAGTCA         | AGATCGGAAGAGCGTCGTGTAGGGAAAGAGTGT         | ERR2019412   |


where we can give the 

* `sample_id` , unique sample identified
* `library_id`, library identifier for repeated libraries. Each (`sample_id`, `library_id`) pair must be
  unique (e.g. `L001`, `L002` for several lanes of one sample, not the Illumina S-number shared by all
  lanes), and each FASTQ file may appear only once across `forward_filename`/`reverse_filename`; the
  pipeline refuses to start otherwise
* `forward_filename`, relative path to the forward read file of that sample
* `reverse_filename`, relative path to the reverse read file of that sample
* `forward_adapter`, adapter sequence from the forward read
* `reverse_adapter`, adapter sequence from the reverse read
* `assembly_ids`, group name for the co-assembly this sample should be used in

A sample can be in several assemblies: give their names with commas between them, such as `ERR2019410,coasm`. The
names of samples, libraries and assemblies start with a letter or digit and have letters, digits, `_` and `-` only.
The pipeline refuses to start otherwise. The names of the read files can stay as they are.
You can either assign an individual `assembly_id` to each sample (e.g. the sample_id again), when you will get
one assembly per sample, or you use the same `assembly_id` for different samples, to create a co-assembly
across them.

There is a convenience script in the script folder to create the sample sheet. For that, you can run

```
cd $PROJECTFOLDER
bash $PIPELINEFOLDER/workflow/scripts/createSampleSheet.sh
```

It creates the `samples.tsv` for the samples located in the `reads/` folder. You may still need to adjust the
adapter sequences in the script for your data.

The script finds the read pairs by their names. By default, it looks for files ending in `.fastq.gz` and
recognises these markers of forward and reverse reads:

| Marker | Example |
|---|---|
| `_R1_`, `_R2_` (Illumina) | `S1_R1_001.fastq.gz`, `S1_R2_001.fastq.gz` |
| `_R1.`, `_R2.` | `S1_R1.fq.gz`, `S1_R2.fq.gz` |
| `.R1.`, `.R2.` | `S1.R1.fq.gz`, `S1.R2.fq.gz` |
| `_1.`, `_2.` (ENA, SRA) | `ERR123_1.fastq.gz`, `ERR123_2.fastq.gz` |

The sample name is the part of the name before the marker, so `Soil_A_R1.fq.gz` is sample `Soil_A`. For Illumina
names, the S-number and lane after it are dropped: `A_S1_L001_R1_001.fastq.gz` is sample `A`.

If your files end differently, for example in `.fq.gz` or `.fastq`, give the ending with `-e` (or `--ending`), with or
without the leading dot:

```
bash $PIPELINEFOLDER/workflow/scripts/createSampleSheet.sh -e fq.gz
```

If they are marked differently, give the markers with `-1` (or `--forward`) and `-2` (or `--reverse`). The example
data, for instance, are named `<NAME>_1_subset.fastq.gz` and `<NAME>_2_subset.fastq.gz`:

```
bash $PIPELINEFOLDER/workflow/scripts/createSampleSheet.sh -1 _1_subset -2 _2_subset
```

`bash $PIPELINEFOLDER/workflow/scripts/createSampleSheet.sh --help` lists the options. If the script finds no read
pairs, it says so and suggests `-e`, `-1` and `-2`:

```
Looking for files in reads/ ending in .fastq.gz...
No forward read files found in reads/ ending in .fastq.gz
If your files end differently, give the ending with -e, such as: bash createSampleSheet.sh -e fq.gz
If they are marked differently, give the markers with -1 and -2, such as: -1 _1_subset -2 _2_subset
Left out: 2 file(s) ending in .fastq.gz without any of the markers; give the markers with -1 and -2
```

It also warns about files whose reverse file is missing, and about samples that appear more than once, such as several
lanes of one sample. The pipeline refuses a sample listed twice, so join the lanes first (see below). For names that
none of these options cover, copy the script to `$PROJECTFOLDER` and adjust it there.

In case you have several lanes for samples, you can concatenate them prior to creating the samples.tsv
script with the script `concatenateFiles.sh`which is in the pipeline folder `workflow/scripts`. Currently, you would need to run the script inside the same folder where the fastq files are located.

# Next steps

The pipeline is now properly configured and you can move on.

Continue with running the pipeline: [Usage](https://github.com/fischuu/Pipeline-Holoruminant-Meta/blob/main/docs/04-Usage.md)
