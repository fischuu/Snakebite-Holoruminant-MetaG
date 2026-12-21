# Module `preprocess` {#sec-module-preprocess}

Raw reads aren't ready for analysis. They contain adapter sequence, bases of poor quality, and in samples from an animal many reads that come from the animal itself. This module removes all of that. Its result, the clean reads, is the input of nearly everything that follows.

```bash
bash run_Snakebite-Holoruminant-MetaG.sh preprocess
```

## The flow

```
results/reads/S.L_{1,2}.fq.gz
        │  preprocess__fastp__run
        ▼
results/preprocess/fastp/S.L_{1,2}.fq.gz
        │  preprocess__bowtie2__map                  (first host, statistics in bovine/)
        ▼
results/preprocess/bowtie2/nonbovine/S.L_{1,2}.fq.gz
        │  preprocess__bowtie2__map                  (next host)
        ▼
       ...
        │  preprocess__bowtie2__store_final
        ▼
results/preprocess/bowtie2/decontaminated_reads/S.L_{1,2}.fq.gz  (the clean reads)
```

With no hosts in `features.yaml`, the arrow goes directly from fastp to the clean reads. The name of the last folder comes from the constant `CLEAN_READS` in `folders.smk`, as all paths do in this pipeline. `S.L` stands for `{sample_id}.{library_id}`, which the constant `LIBRARY` holds.

## Trimming: `preprocess__fastp__run`

This rule runs fastp on one library, and @sec-tool-fastp explains the tool. This is the core of the rule:

```bash
fastp \
    --in1 {input.forward_} --in2 {input.reverse_} \
    --out1 {params.work_prefix}_1.fq --out2 {params.work_prefix}_2.fq \
    --unpaired1 {params.work_prefix}_u1.fq --unpaired2 {params.work_prefix}_u2.fq \
    --html {output.html} --json {output.json} \
    --verbose \
    --adapter_sequence {params.adapter_forward} \
    --adapter_sequence_r2 {params.adapter_reverse} \
    --length_required {params.length_required} \
    --thread {threads} \
    {params.extra}
```

The adapters come from `samples.tsv`, through the functions `get_forward_adapter` and `get_reverse_adapter`. The other options come from `params.yaml`:

| Option | Default | Meaning |
|--------|---------|---------|
| `preprocess: fastp: length_required` | 25 | Throw away reads that are shorter than this after trimming. Nonpareil needs at least 25 bases |
| `preprocess: fastp: extra` | `--trim_poly_g --trim_poly_x` | Further options, here for removing tails of a single base, which two-color sequencers tend to produce |

Note that fastp first writes uncompressed files, into a folder that only this job has. After that, the rule compresses them with `bgzip`, one by one, and tests each file:

```bash
job_tmp work {params.work_prefix}.XXXXXX
[...]
bgzip --compress-level {params.compression} --threads {threads} "$work/$suffix.fq"
mv "$work/$suffix.fq.gz" "${{dest[$suffix]}}"
gzip --test "${{dest[$suffix]}}"
```

`job_tmp` is one of the shell functions that every command of the pipeline starts with, see @sec-pipeline-patterns: it makes the folder and removes it however the job ends, so a failed job leaves no uncompressed reads behind. The level of compression is `compression_level` in `config.yaml`, 6 by default. Until version 0.6 it was 9, which took many times as long for files that were a few percent smaller.

fastp can only use a limited number of threads for its own compression, and `bgzip` is faster here. Only a file that passed the test gets its final name, so if anything fails along the way, the rule fails and you don't get a broken file.

The doubled braces are needed because Snakemake reads single braces as its own placeholders, as @sec-first-rule explains. They turn into normal Bash variables when the command runs.

The log uses the pattern of @sec-pipeline-patterns: it's first written to `{log}.try{resources.attempt}`, and only a successful run moves it to `{log}`.

`preprocess__fastp` is the target, and it asks for the outcome of all libraries.

### What you get

| File | Content |
|------|---------|
| `S.L_1.fq.gz`, `S.L_2.fq.gz` | Read pairs that both passed |
| `S.L_u1.fq.gz`, `S.L_u2.fq.gz` | Reads whose mate was thrown away. They aren't used later |
| `S.L_fastp.html` | Report for a browser |
| `S.L_fastp.json` | The same as data |

## Removing host reads

The pipeline maps the reads against each host genome in turn, and it keeps only the reads that don't map. @sec-tool-bowtie2 explains the mapping.

### `preprocess__bowtie2__build`

Bowtie2 needs an index of each genome, and this rule builds it once per host:

```bash
bowtie2-build --threads {threads} {input.genome} {output.index}
```

The index consists of several files that share the prefix `{output.index}`. Snakemake can't easily follow this, so the rule says `index=touch(HOST_INDEX / "{genome}")`. This makes an empty file with the name of the prefix, and all other rules depend on that file. @sec-file-flags explains `touch`.

### `preprocess__bowtie2__map`

This rule maps one library to one host, and keeps the read pairs that don't map, for the next host or as the clean reads.
Everything happens in one stream, without a file of the alignments:

```bash
job_tmp pipes "$(dirname {output.forward_})/{wildcards.sample_id}.{wildcards.library_id}.pipes.XXXXXX"
mkfifo "$pipes/stats" "$pipes/flagstats" "$pipes/counts"
samtools stats --reference {input.genome} - < "$pipes/stats" > {output.stats} &
stats=$!
samtools flagstats - < "$pipes/flagstats" > {output.flagstats} &
flagstats=$!
awk -F '\\t' '[...]' < "$pipes/counts" > {output.counts} &
counts=$!

bowtie2 --threads {threads} --reorder --rg-id '{params.rg_id}' --rg '{params.rg_extra}' \
        -x {input.index} -1 {input.forward_} -2 {input.reverse_} \
    | tee "$pipes/stats" "$pipes/flagstats" "$pipes/counts" \
    | samtools view -u -f 12 - \
    | samtools fastq -N -0 /dev/null -c {params.compression} -@ {threads} \
        -1 {output.forward_} \
        -2 {output.reverse_}

wait "$stats"
wait "$flagstats"
wait "$counts"
```

Which reads come in depends on the position of the host. The function `reads_for_host_mapping` looks at the order in `HOST_NAMES`: the first host gets fastp's reads, and all others get what the host before left. This is what the output of Snakemake's dry run shows as a chain of jobs, and @sec-chaining explains why it just works: each rule asks for its input, and Snakemake finds the rule that makes it.

Reading the stream from left to right:

- Bowtie2 writes its alignments as text. The read group options `--rg-id` and `--rg` mark them with their library and sample, built by `compose_rg_id` and `compose_rg_extra`. `--reorder` keeps the order of the input, whatever the number of threads, so the same reads give the same files every time.
- `tee` gives every line to three named pipes, and passes it on. A named pipe (`mkfifo`) is a file name that a program writes into and another reads from, without anything on the disk. Behind them, `samtools stats` and `samtools flagstats` write the statistics, and `awk` counts the mapped reads per sequence of the host, the way `samtools idxstats` does. They run in the background (`&`), and `wait` returns the exit status of each, so a failure of the statistics fails the job too.
- `-f 12` keeps reads with both flags 4 and 8, meaning that the read and its mate are both unmapped. A pair in which only one mate maps is treated as host and removed. This is the careful choice, and it loses a few real microbial reads.
- `samtools fastq` writes the two files. It needs the two mates of a pair next to each other, and Bowtie2 writes them one after the other. `-N` adds `/1` and `/2` to the names, and `-0 /dev/null` throws away reads that lack this information. It compresses them by itself, because the names end in `.gz`, and `-c` sets the level, from `compression_level` in `config.yaml`.

The pipes are in a folder of the job's own next to the output, made with `job_tmp`, which removes it however the job ends.

The generic rule `helpers__samtools__flagstats_cram` makes a `.flagstats.txt` from any CRAM, and a run of a version before 0.9 can have left a CRAM of a host mapping behind. Then two rules could make the same file, and Snakemake stops rather than choose. The line `ruleorder: preprocess__bowtie2__map > helpers__samtools__flagstats_cram` after the rule tells it which one to take.

Until version 0.8, this was three steps: the alignments were sorted into a CRAM file, and the counts, the statistics and the reads were made from it, the reads after another sort by name. Version 0.9 compared both on the same reads, with the real Bowtie2 and SAMtools of the pipeline's image: the clean reads are the same pairs, the counts and the flagstats are the same, and the numbers of `samtools stats` (its lines `SN`) are the same, except "is sorted". What differs is the order of the clean reads, now that of the input instead of sorted by name, and the parts of `samtools stats` that need sorted alignments or saw reads in another direction: the coverage (`COV`, `GCD`), the bases per cycle (`GCC`) and a checksum (`CHK`). `samtools sort -M` had turned unmapped reads around to pack them better, and `samtools fastq` turned them back. The report reads only the lines `SN`.

The result in `.chr_alignment_counts.tsv` is a simple count of the reads per chromosome.

Until version 0.4.69, the reads were written through `>(pigz ...)`, and this could cut off the files, as @sec-process-substitution-trap explains. If you have clean reads from an earlier version, check them as `RELEASE_NOTES` describes.

These FASTQ files are temporary, as long as they aren't the last of the chain.

### `preprocess__bowtie2__store_final`

This rule copies the reads at the end of the chain to the place of the clean reads. `reads_after_last_host` finds them. With no hosts, these are fastp's reads.

It is a copy, and not a hard link, though a link would take no time and no space. After a job, Snakemake sets the time of its outputs to now. With a link, input and output are one file, so the input would get that time too, and every rule that had read it before would be older than its input and run again at the next start.

`preprocess__bowtie2__extract_nonhost` asks for these files for all libraries, and `preprocess__bowtie2` is the target of the whole chain.

Since each host removes reads before the next one sees them, you can read how many reads were lost at each step from the sizes of the FASTQ reports, or from `samtools stats` below.

## Checking the result

### `preprocess__samtools`

`preprocess__bowtie2__map` writes `samtools stats` and `samtools flagstats` for each mapping, and `preprocess__samtools` asks for these files. @sec-tool-samtools explains them. `flagstats` tells you quickly how many reads mapped to a host. In rumen samples, you would expect a share of cow reads, and hardly any human ones. A high human share points to contamination in the lab. The share of each host is a result in its own right.

### `preprocess__fastqc__fastp` and `preprocess__fastqc__nonhost`

These two rules ask for FastQC reports of the reads after fastp and after each host. `preprocess__fastqc` is the target for both. `helpers__fastqc` does the real work. Compare the report before and after trimming, and you see if the adapters are gone.

## Things to look at after a run

1. How many reads did fastp keep? The JSON or the HTML report has it. Losing a few percent is normal. Losing half is not.
2. Are the adapters gone? Look at the FastQC report after fastp.
3. How many reads mapped to each host? Look at `flagstats`.
4. How many clean reads does each sample have? A sample with far fewer than the others will produce less of everything later on.

## Real output

@sec-tutorial-preprocess goes through the real output of this module, and how to read it.

## Summary

- fastp trims the reads with the adapters from the sample table.
- Bowtie2 maps them against each host in turn, and only pairs with both mates unmapped go on.
- The order of the hosts in `features.yaml` decides the order of the chain.
- The clean reads at the end are what all later modules read.
- Temporary CRAM and FASTQ files of the chain are removed automatically.
