# HUMAnN {#sec-tool-humann}

## What it does

HUMAnN finds out what a community can do, by profiling gene families and metabolic pathways from the reads. It answers questions like "how much of a certain enzyme family is there, and which species contributes it?"

## How it works

The search works in tiers, starting with what's cheap and precise. HUMAnN uses these steps:

1. **Which species are there?** It takes the profile from MetaPhlAn.
2. **Nucleotide search.** It builds a custom database from the pangenomes of just these species, from the ChocoPhlAn database, and it maps the reads against that with Bowtie2. This is quick, and the result is linked to a species.
3. **Translated search.** The reads that didn't map are translated, and they are compared with a large protein database, UniRef, using DIAMOND. This finds genes of organisms without a pangenome. It's slower, and the results aren't linked to a species, so they appear as "unclassified".
4. **Pathways.** From the gene families it infers pathways, using the MetaCyc database.

The abundances are given in reads per kilobase (RPK), so they are corrected for the length of a gene but not yet for sequencing depth.

## Input

One file of reads, such as FASTQ, plus the databases. Pairing isn't used, so paired reads are simply joined. The MetaPhlAn profile is optional, and HUMAnN would otherwise run MetaPhlAn itself.

## Output

| File | Content |
|------|---------|
| `<name>_genefamilies.tsv` | Abundance of each gene family, in total and per species |
| `<name>_pathabundance.tsv` | Abundance of each pathway |
| `<name>_pathcoverage.tsv` | How complete each pathway is |

In all of these, a line without `|` is the total for that family. A line with `|` is the share of one species. The special lines `UNMAPPED` and `UNINTEGRATED` hold what couldn't be assigned, and they are a useful measure of how much of your sample HUMAnN could explain.

The tool comes with helpers: `humann_renorm_table` normalizes for depth, `humann_join_tables` joins samples, and `humann_regroup_table` translates gene families into other systems, such as KEGG orthologs.

## When to use it

Use it for comparing functions between samples, particularly for human-associated communities where the reference data are best. It's a read-based alternative to annotating an assembly, and it doesn't need any assembly, so it also sees rare organisms that can't be assembled.

The limits are in the databases: much of what's in a rumen sample isn't in ChocoPhlAn, and so it depends on the slower translated search. It's also heavy, with long run times and a need for lots of temporary disk space (see @sec-humann-disk). For new or poorly known communities, the annotation of contigs in @sec-module-contig-annotate is often more informative.

## In this pipeline

The rule `read_annotate__humann__run` joins the clean reads of a library and runs:

```bash
humann --input "$reads" --output {params.out_folder} \
       --threads {threads} \
       --protein-database {input.prot_dbs} \
       --nucleotide-database {input.nt_dbs} \
       --output-basename {params.out_name} \
       --taxonomic-profile {input.mp_out} \
       {params.additional_options}
```

The option `--remove-temp-output` deletes the large intermediate files, but only at the very end. How the rule keeps them small until then is in @sec-humann-disk.

`read_annotate__humann__condense` then joins the tables of all libraries with `humann_join_tables`, into `humann_genefamilies.tsv` and `humann_pathabundance.tsv`, each with one column per library. Until version 0.6 it was a plain concatenation of the gene families, so the result had one block per library, each with its own header.

Only the gene families are declared as output, but the pathway tables are also in the same folder.

### Disk space {#sec-humann-disk}

HUMAnN 3.9 makes many copies of the reads while it works, and it deletes nothing before its last line. These are the files of one library, and how long each of them stays on the disk:

| File | `save_disk_space: "True"` | `"False"` |
|------|---------------------------|-----------|
| The compressed reads of both files, joined | Not written | Until the end |
| The same reads, uncompressed | Until bowtie2 is done | Until the end |
| Again, if the names of the reads have spaces | Not written | Until the end |
| The database of the sample's species, and its index | Until bowtie2 is done | Until the end |
| The alignment as a SAM file | Without base qualities, until DIAMOND starts | Until the end |
| The reads without a match, as FASTA | Until the end | Until the end |
| DIAMOND's hits, twice | Until the end | Until the end |

With the default, `"True"`, the rule gives HUMAnN reads that are already uncompressed, and puts two small scripts in front of bowtie2 and DIAMOND (`workflow/scripts/humann_save_disk/`). They run the real tools with the same options, write only those columns of the SAM file that HUMAnN reads, and delete each file after its last use. HUMAnN calculates with the same alignments, so this doesn't change the method.

Two runs of HUMAnN can still differ in a few genes, with either setting. bowtie2 writes the reads in a different order each time if it has several threads, and DIAMOND's hits depend a little on the order of the reads.

Set the option to `"False"` if you want to look at the temporary files, which also needs `additional_options` without `--remove-temp-output`, or if a newer version of HUMAnN has problems with the two scripts.

The files of all libraries that run at the same time add up. If the space is still too small, run fewer HUMAnN jobs at once, with `--jobs` after the name of the rule.

In both cases the rule removes the temporary files when a job fails, and adds HUMAnN's own log to the log of the rule. If SLURM kills a job so hard that it can't clean up, the next job of the same library does. Anything that's left in folders with the name `<library>_humann_temp_<random letters>` while no HUMAnN job is running can be deleted.

## On real data

This book has no real output of this tool yet. @sec-tutorial-waiting says why, and it will come from a complete run on a cluster.

## Pitfalls

- **Temporary space.** HUMAnN writes its temporary files next to its output, and not to `TMPDIR`, so it's the project's folder that needs the space. It also needs it for each library that runs at the same time. See @sec-humann-disk.
- **Normalizing.** The values are in RPK. To compare samples, you must normalize first, usually to counts per million (CPM) with `humann_renorm_table`.
- **Versions.** The versions of HUMAnN, MetaPhlAn and the ChocoPhlAn database have to fit together. If the profile comes from a version with other species names, HUMAnN finds no matching pangenomes.
- **Comparing `UNMAPPED` between samples.** It depends strongly on the database, and it's not a biological result.

## Reference

Beghini F, et al. (2021). Integrating taxonomic, functional, and strain-level profiling of diverse microbial communities with bioBakery 3. *eLife*. <https://doi.org/10.7554/eLife.65088>
