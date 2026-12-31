# Module `contig_annotate` {#sec-module-contig-annotate}

The module `mag_annotate` annotates genomes. But binning loses a lot: most contigs of a complex community never end up in a bin, and they would be missing from any analysis that starts at the catalogue. This module looks at **all contigs of each assembly**. It predicts their genes, annotates them, and counts how many reads hit each gene and each contig. This gives you a view of the functions of the whole community, whichever organism they belong to.

```bash
bash run_Snakebite-Holoruminant-MetaG.sh contig_annotate

# Or a single tool:
bash run_Snakebite-Holoruminant-MetaG.sh contig_annotate__eggnog
```

## The flow

```
results/assemble/{assembler}/{assembly_id}.fa.gz
        │  contig_annotate__prodigal__run
        ▼
results/contig_annotate/prodigal/{assembly_id}/{assembly_id}.prodigal.fa   (proteins)
results/contig_annotate/prodigal/{assembly_id}/{assembly_id}.prodigal.gtf  (positions)
        │
        ├── contig_annotate__featurecounts__run      counts per gene
        ├── contig_annotate__coverm__run             counts and coverage per contig
        ├── contig_annotate__eggnog                  orthologs and functions
        ├── contig_annotate__eggnog7__run            eggNOG version 7
        ├── contig_annotate__camper__annotate        polyphenol genes
        ├── contig_annotate__diamond__assign         a chosen protein database
        ├── contig_annotate__hmmer__assign           chosen protein profiles
        └── contig_annotate__ncyc__run               nitrogen cycle, only in contig_annotate_extra
```

All results are per assembly, as this module has no catalogue. The target `contig_annotate` asks for all of them, except nCycDB.

## Finding the genes

### `contig_annotate__prodigal__run`

```bash
prodigal -i <(gunzip -c {input.assembly}) \
         -o {output.gtf} \
         -a {output.fa} \
         -p meta -f gff
grep -v '^#' {output.gtf} > {output.gtfplain}
```

@sec-tool-prodigal explains the tool. The rule writes proteins to the `.fa` file and positions to the `.gtf` file. Despite the name, that file is in GFF format, as `-f gff` says. The `_plain` version lacks the comment lines. `contig_annotate__prodigal` is the target.

### `contig_annotate__prodigal__cut`

An assembly can contain many millions of genes, and the search with eggNOG-mapper is slow. So this step cuts the proteins into chunks, which run as separate jobs, using `workflow/scripts/cutProdigal.sh`. A chunk is named after the number of its first protein, with seven digits, so the names sort in the order of the proteins.

| Option | Default | Meaning |
|--------|---------|---------|
| `contig_annotate: prodigal: split` | 1000000 | Size of a chunk, in proteins |

You can't know how many chunks there will be before the step has run. This is why it's a **checkpoint**, the only one in the pipeline, as @sec-checkpoints explains. The functions `contig_annotate_aggregate_annotations_eggnog_search` and `contig_annotate_aggregate_assembly_eggnog_search` read the list of chunks after the checkpoint has finished, through `eggnog_chunks()`, which returns them in the order of the proteins.

## eggNOG-mapper

These rules do what @sec-tool-eggnog describes, in its two steps. Each chunk has its own job in each step.

### `contig_annotate__eggnog__find_homology`

```bash
emapper.py -m diamond --data_dir $DATA_DIR --override --no_annot --no_file_comments --cpu {threads} -i {input.files} ...
```

This is the search with DIAMOND. It only needs the fast DIAMOND database, and this is copied to a folder of the job's own in `nvme_storage` first, if that's configured and the database fits. The copy is removed however the job ends. `--no_annot` stops the program after the search, and leaves a `.emapper.seed_orthologs` file.

### `contig_annotate__eggnog__orthology_chunk`

```bash
emapper.py --data_dir $DATA_DIR \
           --annotate_hits_table {input.seed} \
           --no_file_comments \
           -o {params.out} --output_dir {params.outdir} \
           --override --cpu {threads}
```

This step turns the hits into annotations. It reads a big database all the time, so it should be on fast storage, and many jobs may share one copy on a node. This explains why this rule is so long: it has to make sure that exactly one job copies the database, that the others wait, and that the last job deletes it.

- A **lock** file, `eggnog_data.lock` next to the copy, is taken with `flock` by each job, both to copy and to count itself in or out. The copying happens while the lock is held, so the other jobs simply wait for the lock. If the copying job dies, the system releases its lock, and the next job copies again.
- A **done** file in the copy says that it's complete. Without it, the next job removes what's there and copies again.
- A **counter** file, `eggnog_data.users`, says how many jobs are using the copy. The rule defines a function `before_exit`, which counts a job out however it ends, also when it fails or SLURM ends it with `TERM`, and the last job removes the copy. `before_exit` is called by the trap that every command of the pipeline has (@sec-pipeline-patterns). Until version 0.6 the rule set a trap of its own, which replaced that one, so the log of a failed attempt wasn't kept.

Lock and counter are next to the copy, not in it, so all jobs lock the same file, also while the copy is removed. Before version 0.6.1, the lock was a folder in the copy: a job killed while copying left it there, and the other jobs on the node waited until their time limit. A job that failed was never counted out, so the copy stayed. Only a job killed with `SIGKILL` can still leave the counter too high, and then the copy remains until the node cleans it up. With `copy_dbs: "False"`, all this is skipped.

### `contig_annotate__eggnog__merge_annotations`

This rule joins the chunks into `eggnog_output.emapper.annotations`, in the order of the proteins. Each chunk starts with the line that names the columns (`#query ...`), and only the first of them is kept:

```bash
awk 'FNR == 1 && /^#query/ {{ if (named++) next }} {{ print }}' {input} > {output}
```

Until version 0.6 the chunks were joined in the order in which the folder listed them, each with its line of column names. `contig_annotate__eggnog` is the target.

### `contig_annotate__eggnog7__run`

Version 7 of eggNOG has a new tool, which is called with `workflow/scripts/eggnog7_annotator.sh`. It searches a DIAMOND database and looks up the hits in a master table. Its path comes from the entry `eggnog7` in `features.yaml`. `contig_annotate__eggnog7` is the target.

## Counting reads per gene

### `contig_annotate__cram_to_bam`

featureCounts can't read CRAM, so with `out_type: cram` this rule makes a temporary BAM file. With `out_type: bam` the rule doesn't exist, as it's inside a Python `if`. This is a nice example of @sec-python: the Snakefile decides which rules exist when it's read.

### `contig_annotate__featurecounts__run`

```bash
featureCounts -p -T {threads} -F GFF3 \
              -a {input.gtf} -o {output.file} \
              -t CDS -g ID \
              --tmpDir "$work" \
              {input.bam}
```

This counts the read pairs that fall on each gene, per library and assembly. @sec-tool-featurecounts explains the options. Only libraries that belong to an assembly are counted against it. `contig_annotate__featurecounts` is the target.

## Counting reads per contig

featureCounts only sees the reads that fall on a gene. CoverM looks at the whole contig, with or without genes, and it also says how much of it is covered. @sec-tool-coverm explains the tool and its measures.

### `contig_annotate__coverm__run`

```bash
samtools view -u -F 4 {input} \
    | coverm contig -b /dev/stdin -m {params.methods} {params.filters} \
    > {output}
```

It's the command of `quantify__coverm__contig__run` in @sec-module-quantify, on another alignment: there, the reads were mapped to the MAG catalogue, and here to the assembly itself. So this rule has numbers for contigs that are in no MAG as well. It runs once for each library that belongs to an assembly, and reads the CRAM or BAM file of `assemble__bowtie2__map` directly.

### `contig_annotate__coverm__aggregate`

This rule runs once per assembly and method, and joins the libraries of the assembly into one table with `workflow/scripts/coverm_wide_table.R`, the script that `quantify` uses. A table can't have several assemblies, as each has contigs of its own. `contig_annotate__coverm` is the target.

| Option | Default | Meaning |
|--------|---------|---------|
| `contig_annotate: coverm: methods` | `count`, `covered_bases`, `length`, `tpm` | Which measures to compute, each gives its own table |
| `contig_annotate: coverm: proper_pairs_only` | `true` | Count only reads whose mate maps as expected |
| `contig_annotate: coverm: min_read_percent_identity` | 0 | Count only reads of which at least this percentage of the aligned bases match. 0: no limit |
| `contig_annotate: coverm: min_read_aligned_percent` | 0 | Count only reads of which at least this percentage is aligned. 0: no limit |

**The two counts aren't the same thing.** featureCounts counts read pairs on genes, and CoverM counts single reads on contigs. So don't compare the numbers of one with those of the other.

## Other annotations

### `contig_annotate__camper__annotate`

The same tool as in @sec-module-mag-annotate, here on the proteins from Prodigal. `contig_annotate__camper` is the target.

### `contig_annotate__diamond__assign`

This rule uses `diamond blastp` to compare proteins with each database in `diamond_contig_protein` in `features.yaml`, and it stages them in the same way as the rule for the reads, which @sec-module-read-annotate describes. `contig_annotate__diamond` is the target.

The rule `contig_annotate__diamond__summarise` makes the two summary tables of each database, `summary_a.tsv` and `summary_b.tsv`, with the same script as for the reads, `workflow/scripts/R/diamond_summary.R`. How it reads the names of the hits is a setting, `contig_annotate: diamond: names` in `params.yaml`, as @sec-module-read-annotate explains. Until version 0.6 the target didn't ask for these tables, and a database needed an R script with its name.

### `contig_annotate__hmmer__assign`

```bash
hmmsearch -o {output.out} -A {output.aln} \
    --tblout {output.tblout} --domtblout {output.domtblout} --pfamtblout {output.pfam} \
    --acc --domT {params.domt} --cpu {threads} \
    {input.database} {input.fa}
```

Without `--cpu`, hmmsearch uses 2 cores, whatever the job has. Until version 0.6 the rule didn't pass it.

This searches the proteins with the profiles in the entry `hmmer` of `features.yaml`. By default, these are the three classes of hydrogenases. `--domT` is a minimum score, and it has a value for each database:

| Option | Default | Meaning |
|--------|---------|---------|
| `contig_annotate: hmmer: domt: fefe` | 15.9 | Minimum score for FeFe hydrogenases |
| `contig_annotate: hmmer: domt: nife` | 34.5 | For NiFe hydrogenases |
| `contig_annotate: hmmer: domt: fe` | 54.4 | For Fe hydrogenases |
| `contig_annotate: hmmer: domt: fallback` | 10.0 | For any other database |

If you add your own profiles, set a score for them that makes sense, as 10.0 is only a rough fallback. `contig_annotate__hmmer` is the target.

**`--domT` only filters the domains.** The table of sequences, `{assembly_id}.tblout.tsv`, can still hold hits below the threshold, as @sec-tutorial shows on real data. So use `{assembly_id}.domains-tblout.tsv` for the result, or apply the threshold yourself.

### nCycDB

`contig_annotate__ncyc__prepare_input` counts the proteins of each assembly and writes the table that the Perl script wants. `contig_annotate__ncyc__run` links the protein files into a folder of the job's own and runs the Perl script `NCycProfiler.PL` there, as it takes every file of a folder and writes DIAMOND's hits next to them. These are the same steps as for the reads, this time with `-s prot`. `contig_annotate__ncyc` is the target, and it's only part of `contig_annotate_extra`.

## What you get

| Path in `results/contig_annotate/` | Content |
|------|---------|
| `prodigal/{assembly_id}/{assembly_id}.prodigal.fa` | The proteins |
| `prodigal/{assembly_id}/{assembly_id}.prodigal.gtf` | Their positions |
| `featurecounts/{assembly_id}/{assembly_id}_{sample}.{library}.prodigal_fc.txt` | Reads per gene |
| `coverm/{assembly_id}.{method}.tsv` | Reads per contig, with a column per library |
| `eggnog/{assembly_id}/eggnog_output.emapper.annotations` | The function of each gene |
| `eggnog7/{assembly_id}/{assembly_id}.eggnog.tsv.gz` | The same from eggNOG 7 |
| `camper/{assembly_id}/annotations.tsv` | Polyphenol genes |
| `diamond/{diamond_db}/{assembly_id}.out` | DIAMOND hits |
| `hmmer/{hmmer_db}/{assembly_id}.tblout.tsv` | HMMER hits |

To get the amount of a function in a sample, you join two tables: the annotation of a gene from eggNOG, and the count of that gene from featureCounts.

## Real output

@sec-tutorial-contig-annotate goes through the real output of this module, and how to read it.

## Summary

- This module works on all contigs of each assembly, whether binned or not.
- Prodigal finds the genes, and featureCounts counts the reads on them. CoverM counts the reads on whole contigs.
- The proteins are cut into chunks for eggNOG-mapper, which is why the pipeline needs a checkpoint here.
- The chunks share a copy of the database on the node, and a lock with `flock` and a counter keep them from getting in each other's way.
