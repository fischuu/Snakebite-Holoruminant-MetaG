# Module `assemble` {#sec-module-assemble}

This is the heart of the pipeline. It turns millions of short reads into a catalogue of genomes, known as metagenome-assembled genomes or MAGs. Everything in the modules `quantify` and `mag_annotate` builds on this catalogue.

```bash
bash run_Snakebite-Holoruminant-MetaG.sh assemble
```

## The idea

The reads of a metagenome come from thousands of organisms, all mixed. To get genomes out of this, four steps are needed.

1. **Assemble.** Overlapping reads are joined into longer pieces, the contigs. At this stage, you don't know which contig belongs to which organism.
2. **Bin.** Contigs of one organism look similar: they have a similar base composition, and a similar coverage in each sample, because the amount of an organism in a sample affects all its contigs alike. A binner uses this to sort contigs into groups, the bins.
3. **Refine.** Binners make different mistakes. The pipeline runs three of them, or four with SemiBin2, scores all their bins, and builds the best set from all of them.
4. **Dereplicate.** The same species can come out of several assemblies. dRep keeps one genome per species, which gives the final catalogue.

## The flow

```
clean reads of the libraries of one assembly
        │  assemble__megahit__run or assemble__metaspades__run
        ▼
results/assemble/{assembler}/{assembly_id}.fa.gz  (contigs)
        │  assemble__bowtie2__build__run, assemble__bowtie2__map
        ▼
results/assemble/bowtie2/{assembly_id}.{sample_id}.{library_id}.cram
        │  assemble__concoct__run, assemble__maxbin2__run, assemble__metabat2__run
        ▼
results/assemble/{binner}/{assembly_id}/*.fa.gz  (bins)
        │  the six MAGScoT rules, or the rules of Binette, see below
        ▼
results/assemble/magscot/{assembly_id}.fa.gz  (refined bins)
        │  assemble__drep__split_bins, assemble__drep__run, assemble__drep__catalogue
        ▼
results/assemble/drep/dereplicated_genomes.fa.gz  (catalogue)
```

Here `{binner}` stands for `concoct`, `maxbin2` and `metabat2`, and for `semibin2` if it is switched on. With `refiner: "binette"`, the refined bins are in `binette/` instead of `magscot/`. Note that the last steps collect all assemblies: the wildcard `{assembly_id}` disappears at dRep, and there is one catalogue in the end, however many assemblies you have.

The final target only asks for the catalogue:

```python
rule assemble:
    input:
        MAG_CATALOGUE,
```

Snakemake works out the rest backwards, as @sec-chaining explains.

## Which reads go into which assembly

The column `assembly_ids` of `samples.tsv` decides this, as @sec-setup explains. Three helper functions in `workflow/rules/assemble/__functions__.smk` use it.

`libraries_of_assembly` lists the libraries of one assembly. `assembly_reads(end)` turns this into paths of one mate. These are the clean reads, or fastp's reads if no host is configured. `assembly_alignments` lists the mapping of each library against an assembly. This is how the binners find their input. Its companion `assembly_alignment_indexes` adds the index files.

Contigs and mappings are linked through the constant `CONTIGS`. It holds `results/assemble/<assembler>/{assembly_id}.fa.gz`, where `<assembler>` comes from the configuration. All later rules use this constant, and so they don't care which assembler made the contigs.

## Assembling

Only one of the two assemblers runs in a project, the one named in `config.yaml`. @sec-tool-metaspades and @sec-tool-megahit compare them. In short, metaSPAdes tends to give better assemblies, and it needs much more memory. MEGAHIT is the economical choice, and it's a fall-back if metaSPAdes doesn't finish.

### `assemble__metaspades__run`

```bash
cat {input.forwards} > {output.pooled_forward}
cat {input.reverses} > {output.pooled_reverse}
metaspades.py -1 {output.pooled_forward} -2 {output.pooled_reverse} -o {params.workdir} \
    -t {threads} -m $(({resources.mem_mb} / 1024)) -k {params.settings[kmer_size]} \
    {params.settings[additional_options]}
python {params.script_folder}/contig_ids.py {wildcards.assembly_id} {params.workdir}/contigs.fasta \
    | bgzip -l {params.compression} -@ {threads} > {output.contigs}
tar -cv -I "pigz -{params.compression} -p {threads}" --remove-files -f {output.workdir_archive} {params.workdir}
```

`{params.compression}` is `compression_level` of `config.yaml`, as in all rules that write compressed results.

metaSPAdes takes only one library in this mode, so the rule pools the reads first, and it deletes the pooled files later, because they are `temp()`.

The working folder holds hundreds of thousands of small files, which is bad for a shared file system. So the rule packs it into one archive at the end, and it removes the original. The module `eukaryote` later reads the assembly graph from this archive.

| Option | Default | Meaning |
|--------|---------|---------|
| `assemble: metaspades: kmer_size` | `"21,33,55"` | The k-mer sizes to use. See @sec-tool-metaspades |
| `assemble: metaspades: additional_options` | `"--only-assembler"` | Skips the read error correction, which saves a lot of time and memory |

`-m` is in gigabytes for metaSPAdes, while the resource sets are in megabytes, so the rule divides by 1024. metaSPAdes then stops by itself at this limit, and the rule's next resource set takes over. Before version 0.4.74, the rule passed the megabytes, so there was no real limit, and SLURM killed the job instead.

The target `assemble__metaspades` asks for all assemblies. `metaspades_slots` in `config.yaml` limits how many of these jobs run at once.

### `assemble__megahit__run`

```bash
megahit -1 {params.forwards} -2 {params.reverses} -o {params.workdir} -t {threads} \
    --memory $(({resources.mem_mb} * 900000)) \
    --min-count {params.settings[mincount]} \
    --k-min {params.settings[kmin]} --k-max {params.settings[kmax]} --k-step {params.settings[kstep]} \
    --min-contig-len {params.settings[min_contig_len]} \
    --force --continue --verbose {params.settings[additional_options]}
```

MEGAHIT takes several libraries directly, separated by commas, which `assembly_reads(end, separator=",")` builds.

`--memory` is in bytes, and the rule gives 90% of what the job has. Without it, MEGAHIT plans with 90% of the memory of the whole node, whatever the job got, and SLURM kills the job when it takes more than its share. Until version 0.6 the rule didn't set it.

A failed attempt leaves MEGAHIT's folder behind. With `--continue`, the next attempt goes on from the last checkpoint in it, which saves days after a time limit. MEGAHIT then takes all options from that earlier attempt. So the rule writes the reads and settings that it asked for into `asked.txt` in the folder, and removes the folder at the next attempt if they are no longer the same. Without a checkpoint, MEGAHIT starts new, and `--force` lets it write into the folder that is there already.

| Option | Default | Meaning |
|--------|---------|---------|
| `assemble: megahit: mincount` | 2 | How often a k-mer must occur to count |
| `assemble: megahit: kmin` | 21 | Smallest k-mer. Use 27 for complex communities |
| `assemble: megahit: kmax` | 141 | Largest k-mer. MEGAHIT goes up to this value also with shorter reads. Use 127 for complex communities |
| `assemble: megahit: kstep` | 10 | Step between k-mer sizes |
| `assemble: megahit: min_contig_len` | 1500 | Shorter contigs aren't reported |
| `assemble: megahit: additional_options` | `""` | For example `--no-mercy` for samples with deep coverage |

The target `assemble__megahit` asks for all assemblies.

### The contig names

Both assemblers end with `workflow/scripts/contig_ids.py`, which renames the contigs like this:

```
ERR2019410:bin_NA@contig_00000001
```

This name carries information that later steps read: the assembly, the bin (`NA` until there is a bin), and a number. The `@` separates the genome from the contig, and CoverM uses that later on to add up the contigs of a genome. **Don't change this format**, as several scripts depend on it.

### Your own assemblies

With another value of `assembler`, such as `long_reads`, no assembler runs. Put your files into `results/assemble/long_reads/{assembly_id}.fa.gz`. Rename the contigs first with `workflow/scripts/rename_provided_assemblies.py`, because the format above is required.

## Mapping the reads back

Binners need to know the coverage of each contig in each library.

### `assemble__bowtie2__build__run`

This rule indexes the contigs of one assembly. As in the module `preprocess`, an empty file made by `touch()` stands in for the index. The target `assemble__bowtie2__build` asks for the index of all assemblies.

### `assemble__bowtie2__map`

```bash
bowtie2 --threads {threads} --rg-id '{params.rg_id}' --rg '{params.rg_extra}' \
        -x {input.index} -1 {input.forward_} -2 {input.reverse_} \
    | samtools view -b -o {output.unsorted} -
samtools sort -@ {threads} -m {params.sort_memory} -l {params.compression} -O {SAMTOOLS_OUTTYPE} \
    -o {output.alignment} {output.unsorted}
```

Each library is mapped only to the assemblies it belongs to. So in a co-assembly, every sample of the group is mapped. If each sample has its own assembly, a sample is only mapped to its own assembly, and a binner then has one coverage value per contig. This is one reason why co-assemblies often give better bins.

| Option | Default | Meaning |
|--------|---------|---------|
| `assemble: samtools: mem` | `8G` | Memory for `samtools sort`, per thread. Make sure this multiplied by the threads fits into the job |
| `assemble: samtools: out_type` | `cram` | Change this to `bam` if the mapping rule fails with an error about the CRAM header. Very long contig names can cause this |

The target `assemble__bowtie2` asks for all mappings of all assemblies.

### `assemble__bowtie2__bam`

CONCOCT and MetaBAT2 need BAM files with the mapped reads only, and the mappings are CRAM by default. This rule writes that BAM once for each library and assembly:

```bash
samtools view -b -1 -F 4 -@ {threads} -o {output} {input}
```

`-F 4` leaves out the reads that didn't map, and `-1` is the fastest compression, as the file is `temp()` and goes away when all binners that read it are done. Until version 0.6, CONCOCT and MetaBAT2 each made these files themselves.

## Binning

All binners get the contigs and the mappings, and each produces a folder with one `.fa.gz` file per bin. Three of them always run, and SemiBin2 is a fourth that you can switch on. @sec-tool-concoct, @sec-tool-maxbin2, @sec-tool-metabat2 and @sec-tool-semibin2 explain how they differ.

These rules declare a whole folder as output with `directory()`, because nobody can know beforehand how many bins there will be.

A small or poor assembly may not allow any bin. MetaBAT2 then simply writes none, but MaxBin2, CONCOCT and SemiBin2 stop with an error. The rules catch exactly these cases, as they're a result and not a problem: the folder stays empty, the log has a line that starts with `WARNING`, and the pipeline goes on. Every other error still stops the rule. So one poor assembly doesn't stop a whole project, and its other binners and assemblies still count.

| Binner | When it can't bin | What the rule does |
|--------|-------------------|--------------------|
| MaxBin2 | No contig has `min_contig_len` or more (FragGeneScan then gets nothing), or it finds too few marker genes to start | Checks the length first, and accepts the message about marker genes. Since MaxBin2 ends with 0 after some errors, such as a missing file, success needs its summary file |
| CONCOCT | Fewer than two pieces of 1,000 bp or more | Accepts this message in CONCOCT's own log, and shows the log |
| MetaBAT2 | Writes no bin, without an error | Only writes the warning |
| SemiBin2 | The assembly is empty, has fewer than four contigs of `min_contig_len`, or none that is long enough to learn from | Accepts these messages |

### `assemble__concoct__run`

The rule follows the steps of CONCOCT's manual:

1. `cut_up_fasta.py` cuts the contigs into pieces of 10 kb, so that long contigs get more weight.
2. The BAM files of `assemble__bowtie2__bam` are linked into the working folder and indexed, as the next step needs BAM with an index.
3. `concoct_coverage_table.py` computes the coverage of the pieces.
4. `concoct` clusters the pieces.
5. `merge_cutup_clustering.py` goes back from pieces to contigs.
6. `extract_fasta_bins.py` writes the bins.

At the end only the bins remain. Note the expression `<(zcat {input.contigs})`, which hands the uncompressed contigs to a tool that wants a file name, without writing them to the disk.

The target is `assemble__concoct`. CONCOCT has its own container, `docker["concoct"]`.

### `assemble__maxbin2__run`

MaxBin2 only takes one abundance value per contig:

```bash
samtools coverage {input.alignments} | sed '/^#/d' | cut -f 1,7 > {output}/maxbin2.coverage
run_MaxBin.pl -contig {input.contigs} -abund {output}/maxbin2.coverage -out {output}/maxbin2 \
    -min_contig_length {params.min_contig} -thread {threads} || status=$?
```

Note what the comment of the rule points out: column 7 of `samtools coverage` is the mean depth, which is the abundance that MaxBin2 asks for, and not column 5, the number of covered bases. Also, with several libraries, `samtools coverage` adds them up into one value.

Before MaxBin2, the rule counts the contigs that are long enough, and afterwards it handles the case of too few marker genes, as described above. MaxBin2 runs in its own output folder, as it checks its helper programs through a file whose name is only the current second. In the project folder, which all jobs share, two jobs that started in the same second used the same file, and one of them stopped with "Cannot run Bowtie2". It then renames `.fasta` to `.fa`, compresses the bins, and removes the other files of MaxBin2. The target is `assemble__maxbin2`.

| Option | Default | Meaning |
|--------|---------|---------|
| `assemble: maxbin: min_contig_len` | 1500 | Ignore shorter contigs |

### `assemble__metabat2__run`

```bash
jgi_summarize_bam_contig_depths --outputDepth "$depth" --pairedContigs "$pairs" "${{bams[@]}}"
metabat2 -i {input.contigs} -a "$depth" -o {output}/bin \
    -m {params.min_contig} -t {threads} -v
```

MetaBAT2 uses one depth per contig and library, so it gains the most from having several samples in an assembly. It reads the BAM files of `assemble__bowtie2__bam`, and keeps its two tables in a folder of the job's own (`job_tmp`, see @sec-pipeline-patterns). The target is `assemble__metabat2`.

| Option | Default | Meaning |
|--------|---------|---------|
| `assemble: metabat: min_contig_len` | 1500 | Ignore shorter contigs. MetaBAT2 doesn't accept less than 1500 |

### `assemble__semibin2__run`

```bash
SemiBin2 single_easy_bin -i {input.contigs} -b "${{bams[@]}}" -o "$work/out" \
    --min-len {params.settings[min_contig_len]} --threads {threads} --engine cpu --compression gz \
    --tmpdir "$work/tmp" ${{environment:+--environment "$environment"}} {params.settings[extra]} || status=$?
```

SemiBin2 takes the BAM files of all libraries at once, trains a model on this assembly, and bins with it. It works in a folder of the job's own, and only the bins get into the results. SemiBin2 lets only the owner read its files, so the rule writes them anew, and they get the usual rights of the project. The target is `assemble__semibin2`, which also works while `run` is `"False"`, if you want to look at its bins first.

| Option | Default | Meaning |
|--------|---------|---------|
| `assemble: semibin2: run` | `"False"` | `"True"`: the refiner takes the bins of SemiBin2 as well |
| `assemble: semibin2: min_contig_len` | 1500 | Ignore shorter contigs |
| `assemble: semibin2: environment` | `""` | One of SemiBin2's own models instead of training, such as `human_gut`, `soil` or `global`. It only works for assemblies of one library. The rule trains a model for the others, and says so in its log |
| `assemble: semibin2: extra` | `"--random-seed 1"` | Further options. Without a seed, each run gives other bins |

The bins of a project change with `run`, so it is off by default. For a new project we recommend it. If you switch it on in a project that has its bins already, CONCOCT and MetaBAT2 run again too, since the BAM files that they share with SemiBin2 have to be made again.

## Choosing the refiner

`refiner` in `config.yaml` decides which tool makes one set of bins out of those of all binners, in the same way as `assembler` decides who makes the contigs. Only the chosen one runs.

| | MAGScoT (`"magscot"`, the default) | Binette (`"binette"`) |
|---|---|---|
| Judges bins by | 120 bacterial and 53 archaeal marker genes | CheckM2, a machine learning model on all genes |
| New bins from overlapping ones | Merges those that share markers | Also takes what is common to them, and what is in one of them only |
| Needs | Two small sets of profiles | The database of CheckM2, about 3 GB |
| Drops bins | Under 50% complete | Under 40% complete, or over 10% contaminated |
| Results | `results/assemble/magscot/` | `results/assemble/binette/` |

All later rules read the refined bins through the constant `REFINED_BINS`, `results/assemble/<refiner>/{assembly_id}.fa.gz`, and so don't care which tool made them. The functions `refiner_folder` and `refiner_bin_table` choose the folder, and the table of bins with or without SemiBin2.

## Refining: MAGScoT

MAGScoT takes the bins of all binners, scores them by marker genes, and combines them. @sec-tool-magscot explains the method. Six rules prepare and run it. Everything of one assembly stays in `results/assemble/magscot/{assembly_id}/`.

### `assemble__magscot__prodigal`

Marker genes are proteins, so we need the proteins first:

```bash
zcat {input} \
    | parallel -j {threads} --block 1M --recstart '>' --pipe --keep-order \
        prodigal -p meta -a /dev/stdout -d /dev/null -o /dev/null \
    > {output}
```

Prodigal itself uses one thread. `parallel` splits the FASTA stream into blocks of 1 MB at the start of a record, and it hands each to its own Prodigal. `--keep-order` keeps the result in the original order. `-p meta` is Prodigal's mode for metagenomes.

The comment in the rule explains why it sets its own `TMPDIR`: GNU parallel keeps control files there, and the usual value points to a place that the container can't see. The folder is made with `job_tmp`, so it is removed however the job ends.

### `assemble__magscot__hmmsearch`

```bash
hmmsearch -o /dev/null --tblout "${{hits%.gz}}" --noali --notextw --cut_nc --cpu {threads} \
    {input.hmm} {input.proteins}
```

This rule runs once per assembly and marker set. Its wildcard `{marker_set}` can only be `pfam` or `tigr`, as `wildcard_constraints` says, and these are the two profiles in `features.yaml`. `--cut_nc` uses the score threshold that comes with each profile.

### `assemble__magscot__marker_table`

This rule brings both results into the format MAGScoT wants: protein, marker and e-value. Note that TIGRFAM names the marker in column 3, and Pfam in column 4.

### `assemble__magscot__merge_contig_to_bin`

This rule lists which contig is in which bin of which binner. It reads all bins with `zcat`, and writes one line per contig: bin, contig, binner.

### `assemble__magscot__add_semibin2`

With `assemble: semibin2: run: "True"`, this rule adds the lines of SemiBin2's bins to that table, as `contigs_to_bin.semibin2.tsv`. It is a rule of its own so that the table of the other three stays as it was, and a project without SemiBin2 has nothing to run again.

### `assemble__magscot__run`

```bash
status=0
Rscript --vanilla {params.script_folder}/MAGScoT/MAGScoT.R -i {input.contigs_to_bin} \
    --hmm {input.markers} -o {params.prefix} -t {params.settings[threshold]} \
    {params.settings[extra]} || status=$?
if [ "$status" -ne 0 ]; then
    echo "MAGScoT failed (exit code $status). [...]"
    exit 1
fi
```

A poor assembly is a result and not a problem, and one bad assembly may not stop a whole project. So the rule goes on with empty tables in the cases that can happen, and writes a line that starts with `WARNING` into its log, which says which case it was:

| Case | How the rule knows |
|------|--------------------|
| No binner found a bin | The table of the previous rule is empty. MAGScoT isn't started |
| No marker gene was found | The marker table is empty. MAGScoT isn't started |
| No bin reaches the threshold | MAGScoT ends without an error and without a refined table |
| Only one binner found bins | MAGScoT says "Only output from one binning" and only scores |
| Fewer contigs in bins than bins | MAGScoT says so and ends |

MAGScoT ends with 0 in the last three cases, so the rule reads MAGScoT's messages in its own log to tell them apart. Everything else stops the rule: an error of R, and a table that MAGScoT refuses with "Aborting execution". Until version 0.6, the rule ended with `|| echo "MAGScoT failed, most likely no viable bins"`, which took every failure for an assembly without bins and hid real errors. `tests/no_bins/run_test.sh` tests all these cases with a stand-in for MAGScoT, and `tests/magscot/run_test.sh` tests the merging of the real script.

| Option | Default | Meaning |
|--------|---------|---------|
| `assemble: magscot: threshold` | `"0.5"` | Minimum completeness of a bin, as a fraction |
| `assemble: magscot: extra` | `"--n_iter=1"` | Further options. Here, one round of merging. MAGScoT's own default is 2. See @sec-tool-magscot for the crash that this setting once avoided |

MAGScoT's script comes with the pipeline, in `workflow/scripts/MAGScoT/`.

### `assemble__magscot__label_contigs`

This rule writes the refined bin into each contig name, and it keeps only the contigs in a bin:

```
ERR2019410:bin_NA@contig_00000001      before
ERR2019410:bin_00012@contig_00000001   after
```

Contigs without a bin are dropped here, and they don't go on to the catalogue. The target of the whole section is `assemble__magscot`.

## Refining: Binette

### `assemble__binette__run`

```bash
awk -F '\t' -v OFS='\t' -v folder="$work" '{{ print $2, $1 > (folder "/" $3 ".tsv") }}' {input.contigs_to_bin}
binette --contig2bin_tables "$work"/*.tsv --contigs {input.contigs} --proteins {input.proteins} \
    --checkm2_db {input.reference_data} --outdir {params.folder} --threads {threads} \
    --min_completeness {params.settings[min_completeness]} \
    --max_contamination {params.settings[max_contamination]} \
    --contamination_weight {params.settings[contamination_weight]} \
    --no-write-fasta-bins --no-progress --force {params.settings[extra]}
```

Binette takes the same table of bins as MAGScoT, which the `awk` splits into one file per binner, and the same proteins, so `assemble__magscot__merge_contig_to_bin` and `assemble__magscot__prodigal` run for it too. @sec-tool-binette explains the method.

What Binette has computed stays in `temporary_files/` after a failure, and the next attempt goes on from there. `--force` lets it start over if the bins have changed since. Without any bin, the rule writes empty tables and a `WARNING`, and if no bin is good enough, the log says that too.

| Option | Default | Meaning |
|--------|---------|---------|
| `assemble: binette: min_completeness` | 40 | Minimum completeness of a bin, in percent |
| `assemble: binette: max_contamination` | 10 | Maximum contamination of a bin, in percent |
| `assemble: binette: contamination_weight` | 2 | The score is completeness minus this times contamination |
| `assemble: binette: extra` | `""` | Further options, such as `--low_mem` |

### `assemble__binette__label_contigs`

This rule does the same as `assemble__magscot__label_contigs`, with the same script: `binette_bin1` becomes `bin_000001` in the names of the contigs. The target is `assemble__binette`.

## Dereplicating: dRep

### `assemble__drep__split_bins`

dRep wants one file per genome. This rule splits the contigs of all assemblies by their bin, with `workflow/scripts/split_bins.sh`. Since the assembly is part of the name, bins from different assemblies don't get mixed up. The script takes the bin from the full name of a contig (`:bin_<number>@`), and stops if a file is missing or a contig has no bin.

### `assemble__drep__run`

```bash
rm -rf {DREP}/{{data,data_tables,dereplicated_genomes,figures,log}}
find {input} -name '*.fa' | sort > {DREP}/genomes.txt
dRep dereplicate {DREP} -g {DREP}/genomes.txt -p {threads} \
    -comp {params.settings[completeness]} -con {params.settings[contamination]} \
    -pa {params.settings[P_ani]} -sa {params.settings[S_ani]} -nc {params.settings[nc]} \
    {params.settings[extra]}
```

The `rm` removes what a failed attempt may have left, because dRep won't start in such a folder. The genomes are given as a list in a file, which dRep reads when `-g` has one name: thousands of file names on the command line can be more than the system allows. @sec-tool-drep explains the method.

Before dRep, the rule checks that at least one assembly has a bin. Assemblies without bins are fine, but if there's no bin at all, there's nothing to dereplicate, and the rule stops with a message that says so. `quantify` and `mag_annotate` need the catalogue, while `read_annotate`, `contig_annotate` and `eukaryote` can still run on their own.

After dRep, the rule checks that there are genomes, and it stops with a message if there aren't. This is needed because dRep can report that CheckM failed, and still exit with 0.

| Option | Default | Meaning |
|--------|---------|---------|
| `assemble: drep: completeness` | 50 | Minimum completeness of a genome, in percent |
| `assemble: drep: contamination` | 50 | Maximum contamination, in percent |
| `assemble: drep: P_ani` | 0.9 | Primary clustering threshold, using a fast estimate |
| `assemble: drep: S_ani` | 0.95 | Secondary clustering threshold. 95% ANI is the usual definition of a species |
| `assemble: drep: nc` | 0.1 | Minimum share of the genome that two genomes must have in common |
| `assemble: drep: extra` | `" "` | Further options |
| `assemble: drep: quality` | `"checkm1"` | Who judges completeness and contamination: `checkm1`, the CheckM 1 that dRep runs itself, or `checkm2` |

With the default of `S_ani`, the catalogue holds about one genome per species. For strain-level questions, you would raise it to 0.99.

Note also the permissive limits for completeness and contamination: a genome with 50% contamination is a poor one, dRep's own defaults are 75 and 25, and the usual limit for a MAG of medium quality is 10% contamination. The defaults stay at 50 and 50 so that the catalogue of a project doesn't change with an update of the pipeline. For a new project, consider stricter limits, and look at `results/mag_annotate/summary/mags.tsv` in @sec-module-mag-annotate before using a genome.

### `assemble__checkm2__bins`

dRep judges the bins with CheckM 1, while `mag_annotate` judges the MAGs with CheckM2, which is newer and better with genomes of lineages it has never seen. With `assemble: drep: quality: "checkm2"`, this rule runs CheckM2 on all bins first, with the database of `mag_annotate`, and writes its numbers as the table that dRep takes with `--genomeInfo`:

```bash
checkm2 predict -i {input.bins} -x .fa -o "$workdir" -t {threads} \
    --database_path {input.reference_data} --remove_intermediates
```

CheckM2 names a genome after its file without `.fa`, and dRep wants the name of the file, so an `awk` adds it, and stops if CheckM2's table lacks one of the columns `Name`, `Completeness` and `Contamination`. dRep then runs no CheckM 1, and the table is the second input of `assemble__drep__run`, whose `find` skips it, as it only looks for `*.fa`. `drep_settings` adds `--genomeInfo` to `extra`, and with `checkm1` it gives the settings exactly as before version 0.9, so that Snakemake doesn't run dRep again in a project from before. `assemble__checkm2` is the target.

This was tried with the real dRep of the pipeline's image on four small genomes and a table in CheckM2's format: dRep took the numbers, ran no CheckM, left out the genome with 30% contamination and the one with 40% completeness, kept the more complete of two genomes of one species, and wrote all tables that the report reads. CheckM2 itself wasn't run, as its database is too large for that computer: its column names come from the code of CheckM2 1.0.2 in the image.

`checkm2` changes which genomes get into the catalogue, and with it everything in `quantify` and `mag_annotate`, so it isn't the default. For a new project it's the better choice, together with stricter limits.

### `assemble__drep__catalogue`

This rule concatenates all genomes into one file, `dereplicated_genomes.fa.gz`, the MAG catalogue. The target is `assemble__drep`.

## What you get

| Path in `results/assemble/` | Content |
|------|---------|
| `{assembler}/{assembly_id}.fa.gz` | The contigs |
| `{assembler}/{assembly_id}.tar.gz` | The working folder of the assembler |
| `bowtie2/{assembly_id}.{sample}.{library}.cram` | The mapping |
| `concoct/`, `maxbin2/`, `metabat2/`, `semibin2/` | The bins of each binner |
| `magscot/{assembly_id}/magscot.refined.out` | The refined bins with their scores |
| `magscot/{assembly_id}.fa.gz` | The contigs in refined bins |
| `binette/` | With `refiner: "binette"`: the same, with the quality of the bins in `{assembly_id}/final_bins_quality_reports.tsv` |
| `drep/dereplicated_genomes/` | One FASTA per genome |
| `drep/dereplicated_genomes.fa.gz` | The MAG catalogue |

## What to look at after a run

1. **Assembly:** how many contigs over 1500 bases, and how long are they? @sec-tool-quast explains the numbers.
2. **Mapping rate:** how many clean reads map back to their assembly? If only a small share does, much of the community isn't assembled.
3. **Logs of the refiner:** did every assembly give bins?
4. **dRep:** how many genomes came in, and how many are left?

## Real output

@sec-tutorial-assemble goes through the real output of this module, and how to read it.

## Summary

- Contigs are made by one assembler, and reads are mapped back to them.
- Three binners, or four with SemiBin2, sort the contigs into bins, and MAGScoT or Binette makes the best set out of them.
- dRep reduces the bins of all assemblies to one catalogue, with about one genome per species.
- The contig names carry information, and they must keep their format.
- An assembly that allows no bins is a result: the binners and MAGScoT leave a `WARNING` in their logs and go on. Only if no assembly has any bin does dRep stop.
- A failure of MAGScoT is treated as "no bins", so check its log if bins are missing.
