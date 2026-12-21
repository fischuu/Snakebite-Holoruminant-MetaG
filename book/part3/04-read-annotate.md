# Module `read_annotate` {#sec-module-read-annotate}

This module asks what is in a sample before anything is assembled: which organisms, how many of each, which functions, and how well the sequencing covered the community. All tools work on the reads directly, and each answers a slightly different question. This is the module that needs the largest databases.

```bash
bash run_Snakebite-Holoruminant-MetaG.sh read_annotate

# Or a single tool:
bash run_Snakebite-Holoruminant-MetaG.sh read_annotate__kraken2
```

## The tools at a glance

| Target | Tool | Answers | Reads it uses |
|--------|------|---------|---------------|
| `read_annotate__kraken2` | @sec-tool-kraken2 | Which taxon does each read belong to? | After fastp |
| `read_annotate__krona` | @sec-tool-krona | Kraken2's answer as an interactive chart | |
| `read_annotate__singlem` | @sec-tool-singlem | Which organisms, from marker genes, and how much of the sample is microbial? | Clean |
| `read_annotate__sylph` | @sec-tool-sylph | Which known genomes are in the sample? | Clean |
| `read_annotate__metaphlan` | @sec-tool-metaphlan | Which organisms, from clade-specific genes? | Clean |
| `read_annotate__humann` | @sec-tool-humann | Which gene families and functions? | Clean |
| `read_annotate__phyloflash` | @sec-tool-phyloflash | Which small-subunit rRNA genes? | Clean |
| `read_annotate__diamond` | @sec-tool-diamond | Which proteins of a chosen database, such as CAZymes? | Clean |
| `read_annotate__nonpareil` | @sec-tool-nonpareil | How well did the sequencing cover the community? | Clean |
| `read_annotate__ncyc` | @sec-tool-ncyc | Which genes of the nitrogen cycle? Only in `read_annotate_extra` | Clean |

Why so many? No single profiler is right for all questions, and they fail in different ways. If three of them agree that a sample is dominated by Prevotella, you can believe it. If they disagree, you've learned something about the sample, or about the databases. For a large project, you would pick the ones you need and not run all of them. Each can be called on its own.

Note the different starting points: Kraken2 reads what fastp left, **before** host removal. So its report also shows you the host, which the others can't. The other tools read the clean reads.

## Fast storage for big databases

Before the rules, one mechanism needs explaining, since the rules of Kraken2 and DIAMOND are long because of it.

Kraken2 with the standard database has to read 140 GB from disk, and on a network file system this takes very long. So the rule first copies the database to a fast local place. It has three choices:

1. `/dev/shm`, memory used as a disk, if the database fits and `kraken2_shm` is `"True"`
2. The local NVMe disk, if the database fits there
3. The original place, without copying, but only as a last resort

This is the same for Kraken2 and DIAMOND, so it's one shell function, `stage_database`, which every command of the pipeline has (@sec-pipeline-patterns). The rule of Kraken2 calls it like this:

```bash
stage_database db {wildcards.kraken_db} {input.database} "$fast" "{params.nvme_dir}" \
    {resources.attempt} {resources.max_attempt} "*.k2d"
```

The function measures the database with `du` and what is free with `df`. It copies the files `*.k2d` into the first of the two places that has room, and puts the place to read the database from into `$db`. If the database fits nowhere, the attempt fails on purpose, so that the next one starts with the next resource set, which may offer a bigger disk. Only the last attempt reads from the slow original place.

Each job copies the database into a folder of its own, which `mktemp -d` makes in the configured place, for example `/dev/shm/standard.k3Xq9a`. Several jobs on one node often stage the same database at the same moment, for example the DIAMOND jobs of different samples, and with one shared folder they got in each other's way: a copy failed with `cp: cannot create regular file ...: File exists`, or a job deleted the database while another one still read it. Before version 0.6.1 this could happen.

The copy is removed however the job ends: when it's done, when a command fails, and when SLURM ends it with `TERM` at its time limit. Only a job killed with `SIGKILL` leaves its copy behind, until the node cleans up. This can be a reason why a later job on the same node sees less space.

Until version 0.6 each rule had this logic in its own command, in slightly different forms. `tests/shell_prefix/run_test.sh` and `tests/diamond_staging/run_test.sh` test the function.

With `copy_dbs: "False"` nothing is copied, and the database is read in place.

## Kraken2

### `read_annotate__kraken2__assign`

This is the only rule of the module that handles many samples in one job. Kraken2 loads its database for each run, and with a database in memory it's much quicker to reuse that one copy for all samples than to copy it for each. This has a consequence: the job gets all samples, so it's long, and if it dies, or one sample is added, all samples of this database run again.

`read_annotate: kraken2: batches` in `params.yaml` splits the libraries into that many jobs, each with its own copy of the database. With the default 1, there is one job and the rule is `read_annotate__kraken2__assign`, as before version 0.9. With more, each batch is a rule of its own, named `read_annotate__kraken2__assign` with `__batch<N>` at the end, because each has other result files, and a `for` loop around the rule makes them:

```python
for _batch, _libraries in KRAKEN2_BATCHES:
    _name = kraken2_rule_name(_batch, _KRAKEN2_BATCH_COUNT)
    [...]
    rule read_annotate__kraken2__assign:
        [...]
        name:
            _name
```

`kraken2_batches` puts a library into a batch by a checksum of its name (CRC-32 of `S.L`), so a new sample changes only the batch it falls into, and the other batches don't run again. All batches take the line of `read_annotate__kraken2__assign` in `escalation.yaml`. A good number is what the 36 hours of `full_node` can take: the job's benchmark file says how long one batch took.

After staging, it loops over the samples:

```bash
kraken2 \
    --db "$db" \
    --threads {threads} \
    --gzip-compressed \
    --paired \
    --report "$report" \
    --memory-mapping \
    {params.extra} \
    "$forward" "$reverse" \
    2> "$sample_log" \
    | pigz --processes {threads} > "$out_gz"
```

`--memory-mapping` makes Kraken2 read the database files directly instead of loading them into its own memory. This is why they should be on a fast place, and why this saves memory when the files are in `/dev/shm`.

`{params.extra}` is `read_annotate: kraken2: extra` in `params.yaml`, which is empty by default. Kraken2 reports a species for a read that shares a single k-mer with it, so large databases give many species that aren't there. `"--confidence 0.1 --minimum-hit-groups 3"` asks for more evidence and is a common choice for a new project. It changes all reports, so it isn't the default.

Without the option `--output`, Kraken2 writes its per-read output to the standard output, which goes through a pipe into `pigz`. Its messages go to the standard error, and so to the log of the sample.

The wildcard is `{kraken_db}`, so this rule runs once per database in `features.yaml`, and with batches once per batch and database. The log of a job is `results/read_annotate/kraken2/{kraken_db}.log`, with batches `{kraken_db}.batch<N>.log`.

| File in `results/read_annotate/kraken2/{kraken_db}/` | Content |
|------|---------|
| `{sample}.{library}.report` | The summary per taxon, which is what you normally read |
| `{sample}.{library}.out.gz` | One line per read |
| `{sample}.{library}.log` | What Kraken2 printed, with the share of classified reads |

`read_annotate__kraken2` asks for the reports of all samples and databases.

### `read_annotate__krona__visualize`

This rule turns each report into an interactive chart:

```bash
ktImportTaxonomy -q 0 -t 5 -m 3 {input} -o {output} --tax {params.krona_db}
```

The options say which columns of the report to use: the taxon from column 5, and its reads from column 3. `-q 0` says that there are no read names. @sec-tool-krona explains why this matters, that charts from versions before 0.4.69 are wrong, and that versions before 0.6.4 also wrote thousands of small files, which you can delete.

`read_annotate__krona` asks for one HTML file per sample and database.

## SingleM

### `read_annotate__singlem__pipe`

This rule runs `singlem pipe` on one library and writes three tables: the marker gene sequences (`otu_table`), the same in a form that can be combined later (`archive.json`), and the species profile (`condense.tsv`).

The rule writes the free space of `$TMPDIR` into the log, as SingleM can need a lot of it, and an error of a full disk is easier to see that way.

A comment in the rule points out that SingleM's documentation recommends raw reads. The pipeline uses clean reads here so that all tools see the same data.

### `read_annotate__singlem__condense`

This rule combines the `archive.json` files of all samples into one profile, `singlem.tsv`.

### `read_annotate__singlem__microbial_fraction`

This rule estimates which share of a library comes from Bacteria and Archaea, by comparing the profile with the amount of sequence. This is often the first number you want for a host-associated sample.

### `read_annotate__singlem__aggregate_microbial_fraction`

This rule stacks these results into one table with `csvstack`. `read_annotate__singlem` is the target.

## sylph

### `read_annotate__sylph__profile`

This is one simple call per library. Unlike the others, it reports genomes rather than taxa, and it needs no mapping or marker gene step:

```bash
sylph profile {input.db} -1 {input.forwards} -2 {input.reverses} -t {threads} > {output}
```

`read_annotate__sylph` asks for one table per library. There's no step that combines them. Note that the name of the first rule breaks the usual naming pattern, without the double underscore before `profile`.

## MetaPhlAn

### `read_annotate__metaphlan__run`

```bash
metaphlan {input.forward_},{input.reverse_} \
          --bowtie2out {output.bt2_out} \
          --nproc {threads} \
          --input_type fastq \
          -o {output.mp_out} \
          --bowtie2db {input.data} \
          {params.index}
```

`{params.index}` is `--index <version>` if `databases: metaphlan4_index` in `features.yaml` names a version of the database, such as `mpa_vJun23_CHOCOPhlAnSGB_202403`. Without it, MetaPhlAn takes the newest one that it finds in the folder, so the profiles depend on what is in the folder that day. Set it when the folder has several versions, or to be sure that all libraries of a project are profiled with the same one.

`--bowtie2out` keeps the intermediate mapping, so that MetaPhlAn could be rerun with other settings without mapping again.

### `read_annotate__metaphlan__condense`

This rule merges the profiles into one table with `merge_metaphlan_tables.py`. `read_annotate__metaphlan` is the target.

## HUMAnN

### `read_annotate__humann__run`

HUMAnN doesn't use the pairing of the reads, so the rule simply puts both files together first. The profile of MetaPhlAn is an input, which tells HUMAnN which species to look at first, so this rule runs after MetaPhlAn:

```bash
gzip -cd {input.forward_} {input.reverse_} 2>> {log} | tr -d ' ' > "$reads"
humann --input "$reads" --output {params.out_folder} \
       --threads {threads} \
       --protein-database {input.prot_dbs} \
       --nucleotide-database {input.nt_dbs} \
       --output-basename {params.out_name} \
       --taxonomic-profile {input.mp_out} \
       {params.additional_options}
```

| Option | Default | Meaning |
|--------|---------|---------|
| `read_annotate: humann: additional_options` | `--remove-temp-output` | Removes HUMAnN's large intermediate files at the end |
| `read_annotate: humann: save_disk_space` | `"True"` | Writes fewer and smaller intermediate files, and deletes each one after its last use. `"False"` leaves them as HUMAnN makes them |

The intermediate files are in `results/read_annotate/humann/`, in a folder per library that the rule removes however the job ends. They can be much larger than the reads, so on large data sets this folder needs a lot of space, and `TMPDIR` doesn't matter. @sec-humann-disk explains which files these are, and what `save_disk_space` does about them.

### `read_annotate__humann__condense`

This rule joins the tables of all libraries with HUMAnN's own `humann_join_tables`: the gene families into `humann_genefamilies.tsv`, and the abundances of the pathways into `humann_pathabundance.tsv`. Each is a table with one line per gene family or pathway and one column per library. Only the libraries of `samples.tsv` are joined, as the rule gives the tool a folder of its own with links to their tables. `read_annotate__humann` is the target.

Until version 0.6 this rule was a plain `cat` of the gene families, so the file held one block per library, each with its own header, and the pathways weren't joined at all. HUMAnN has written the tables of pathways of each library all along, `{sample_id}.{library_id}_pathabundance.tsv` and `_pathcoverage.tsv`, and they are declared as results now.

## phyloFlash

### `read_annotate__phyloflash__run`

```bash
phyloFlash.pl -dbhome {input.phyloflash_dbs} \
              -lib {params.lib} -CPUs {threads} \
              -read1 {input.forward_} -read2 {input.reverse_} \
              -almosteverything
mkdir -p {params.outdir}
mv {params.lib}.* {params.outdir}
```

phyloFlash writes to the current folder, which here is the project folder, and so the rule moves the files afterwards. The library name uses an underscore instead of a dot, as in `ERR2019410_lib1`. `-almosteverything` switches on the optional analyses, except the one with EMIRGE.

### `read_annotate__phyloflash__condense`

This rule concatenates the logs of all libraries. `read_annotate__phyloflash` is the target.

## DIAMOND

### `read_annotate__diamond__assign`

This rule compares the reads with a protein database. It does its staging in nearly the same way as Kraken2, into a folder of its own job, and then runs twice, once per read file:

```bash
diamond blastx -d "$DB_LOC" -q {input.forwards} -o {output.out_R1} -p {threads} --max-target-seqs {params.max_target_seqs}
diamond blastx -d "$DB_LOC" -q {input.reverses} -o {output.out_R2} -p {threads} --max-target-seqs {params.max_target_seqs}
```

The two files aren't linked: each read gets its own best hit, also when the two mates of a pair disagree.

| Option | Default | Meaning |
|--------|---------|---------|
| `read_annotate: diamond: max-target-seqs` | 1 | How many hits to keep per read |

The wildcard `{diamond_db}` is a name in `features.yaml`.

### `read_annotate__diamond__summarise`

This rule runs `workflow/scripts/R/diamond_summary.R`, which turns the hits of all libraries into two feature tables, `summary_a.tsv` and `summary_b.tsv`, with the features as rows and the libraries as columns. What a feature is depends on how the names of the database are built, and this is a setting for each database:

| `read_annotate: diamond: names: <database>` | For names like | `summary_a.tsv` | `summary_b.tsv` |
|------|------|------|------|
| `families` | `<protein>\|<family>\|<family>`, as in CAZy and FunGene | A hit counts once for each of its families | A hit is shared among its families, so the sums are the numbers of hits |
| `whole` | Anything else, as in KEGG | A hit counts for the name as it is | The same table |

A database without a line is read as `whole`, so a database of your own needs nothing but its line in `features.yaml`. Until version 0.6 there was one R script per database, found by its name, and the rule failed for a database without one. `read_annotate__diamond` is the target.

## Nonpareil

### `read_annotate__nonpareil__run`

Nonpareil only uses one read of each pair, and it needs an uncompressed file:

```bash
lines=$(zcat {input.forward_} | tee "${{prefix}}_1.fq" | wc -l)
reads=$((lines / 4))
[...]
nonpareil -s "${{prefix}}_1.fq" -T kmer -b "$prefix" -f fastq -t {threads} -X "$queries"
rm -f "${{prefix}}_1.fq"
```

It counts the reads while it unpacks them, as Nonpareil stops if the query reads are more than 10% of all reads. For a small library, the rule therefore lowers the number of query reads to 10%, and it skips Nonpareil if there are fewer than 1,000 reads.

| Option | Default | Meaning |
|--------|---------|---------|
| `read_annotate: nonpareil: X` | 1000 | How many reads to compare against the rest. Smaller is quicker, but less precise. 1000 is the tool's own default |

All four outputs are marked `touch()`. The reason is in the comment of the rule: if a library is too small and Nonpareil is skipped, there are no results. `touch()` then makes empty files, so that Snakemake still sees the files that it expects, as @sec-file-flags explains.

### `read_annotate__nonpareil__aggregate`

This rule runs `workflow/scripts/nonpareil_summary.R`, which reads all results and writes `nonpareil.tsv`, with one line per library. Libraries without a result are left out. `read_annotate__nonpareil` is the target.

## nCycDB

These rules are only part of the target `read_annotate_extra`, not of `read_annotate` or `all`.

### `read_annotate__ncyc__prepare_input`

This rule counts the reads of each file of the listed libraries and writes the table that the Perl script expects, using `workflow/scripts/prepare_ncyc_inputs.sh`.

### `read_annotate__ncyc__run`

This rule runs `workflow/scripts/NCycProfiler.PL`, which comes with the pipeline, on all samples at once. It uses DIAMOND for the search, and writes one table, `ncyc_results.tsv`. The script takes every file of a folder and writes DIAMOND's hits next to them. So it gets a folder of the job's own with links to the reads of the listed libraries, and not the folder of the clean reads, where it used to leave its hits and where the reads of a library that was taken out of `samples.tsv` would still count. `read_annotate__ncyc` is the target.

## The options in one place

All options of this module in `params.yaml` are listed above. Everything else, such as the choice of databases, is in `features.yaml`, and the fast storage is set in `config.yaml`.

## What to look at after a run

1. **Kraken2:** what share of the reads was classified at all? In rumen samples, a low value is normal, because many rumen microbes aren't in the standard database. It says more about the database than about your sample.
2. **SingleM microbial fraction:** does it fit with what you know about the sample?
3. **Nonpareil:** is the coverage high enough? If it's low, a deeper sequencing would find many more organisms, and few MAGs are to be expected.
4. **Compare the profilers:** do they agree on the dominant groups?

## Real output

@sec-tutorial-read-annotate goes through the real output of this module, and how to read it.

## Summary

- The tools work on the reads, and each answers another question. You can run each on its own.
- Kraken2 uses the reads after fastp. The others use the clean reads.
- Kraken2 and DIAMOND copy their database to fast storage, and fail on purpose if it doesn't fit, so that a bigger resource set can take over.
- A new DIAMOND database needs a matching R script.
- nCycDB is only part of `read_annotate_extra`.
