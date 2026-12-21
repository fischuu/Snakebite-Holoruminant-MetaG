# Module `mag_annotate` {#sec-module-mag-annotate}

The catalogue from @sec-module-assemble is a set of DNA sequences. This module finds out what they are: how good each genome is, which organism it comes from, and what it can do.

```bash
bash run_Snakebite-Holoruminant-MetaG.sh mag_annotate

# Or a single tool:
bash run_Snakebite-Holoruminant-MetaG.sh mag_annotate__checkm2
```

## The tools at a glance

| Target | Tool | Answers | Works on |
|--------|------|---------|----------|
| `mag_annotate__quast` | @sec-tool-quast | How long and how fragmented are the sequences? | Catalogue |
| `mag_annotate__checkm2` | @sec-tool-checkm2 | How complete and how contaminated is each genome? | Each genome |
| `mag_annotate__gtdbtk` | @sec-tool-gtdbtk | Which organism is it? | Each genome |
| `mag_annotate__phylophlan` | @sec-tool-phylophlan | Which known species-level group does it belong to? | Each genome |
| `mag_annotate__dram` | @sec-tool-dram | What can the genomes do, in metabolism? | Catalogue |
| `mag_annotate__dram_mags` | @sec-tool-dram | The same per assembly | Binned contigs |
| `mag_annotate__camper` | @sec-tool-camper | Which polyphenol-related genes? | DRAM's genes |
| `mag_annotate__bakta` | @sec-tool-bakta | Standardized gene annotation | Catalogue |
| `mag_annotate__bakta_mags` | @sec-tool-bakta | The same per assembly | Binned contigs |
| `mag_annotate__eggnog` | @sec-tool-eggnog | Which orthologous groups do the genes belong to? | Catalogue |
| `mag_annotate__proteinortho` | @sec-tool-proteinortho | Which genes are shared between assemblies? | Bakta's proteins |
| `mag_annotate__summary` | A script of the pipeline | All of the above for each genome, in one line | CheckM2, GTDB-Tk, DRAM |

Notice the order they depend on each other. DRAM reads the taxonomy from GTDB-Tk, CAMPER reads DRAM's genes, and Proteinortho reads Bakta's proteins. Snakemake takes care of this if you call a single tool.

All rules of this module share the path `results/mag_annotate/<tool>/`.

**Start with CheckM2.** Everything else says something about the genomes, but only CheckM2 tells you which genomes to trust. The table of `mag_annotate__summary`, at the end of this chapter, puts its numbers next to the taxonomy of each genome.

## Quality

### `mag_annotate__quast`

```bash
quast -o {output} -t {threads} {input}
```

Note that the input is the whole catalogue as one file. So this gives numbers for the catalogue as a whole, and not per genome.

### `mag_annotate__checkm2__predict`

```bash
checkm2 predict -i {input.genomes} -x .fa.gz -o "$workdir" -t {threads} \
    --database_path {input.reference_data} --remove_intermediates
mv "$workdir/quality_report.tsv" {output}
```

This rule writes `quality_report.tsv`, with one line per genome. CheckM2 wants to make its own output folder, so the rule works in a temporary folder and moves the result. `mag_annotate__checkm2` is the target.

## Taxonomy

### `mag_annotate__gtdbtk__classify`

```bash
GTDBTK_DATA_PATH={input.reference_data} gtdbtk classify_wf \
    --genome_dir {input.genomes} -x fa.gz --out_dir {GTDBTK} --cpus {threads} --skip_ani_screen
```

GTDB-Tk needs a lot of memory, which is why this rule has the resource set `large`. Note the three points in the rule:

- `--skip_ani_screen` skips the first comparison against all reference genomes, which needs an additional database.
- GTDB-Tk treats Bacteria and Archaea separately, so it writes two tables. Only if there are archaea does the second exist. The rule joins them into `gtdbtk.summary.tsv`, or it copies the bacterial table if there's only one.
- The working folders `align`, `classify` and `identify` are packed into archives.

If a MAG can't be placed, GTDB-Tk reports it in the warnings. `mag_annotate__gtdbtk` is the target.

### `mag_annotate__phylophlan`

```bash
phylophlan_assign_sgbs -i {input} \
                       -d {params.database} \
                       --database_folder {params.database_folder} \
                       -e fa.gz \
                       -o {params.result} \
                       --nproc {threads} \
                       --verbose \
                       --overwrite
```

This assigns each MAG to a species-level genome bin. The database comes from `features.yaml`, under `databases`, `phylophlan`, `sgb`. The last part of that path is the name (`-d`), and the rest is the folder. So `resources/databases/phylophlan/SGB.Jun23` gives the name `SGB.Jun23`. The entries `amphora2` and `phylophlan` aren't used by this rule.

A project with an older `features.yaml` has no `sgb` entry. Then the rule looks for `SGB.Jun23` in the folder of the first entry of the list. With the default paths, that's the same place. If PhyloPhlAn doesn't find the database, it tries to download it into that folder, so check the path first.

## Function

### DRAM on the catalogue

DRAM works in two steps, and between them one small repair.

`mag_annotate__dram__annotate` predicts genes and compares them with DRAM's databases:

```bash
DRAM.py annotate -i {input.catalogue} -o {_DRAM_TABLES} --threads {threads} \
    --gtdb_taxonomy {input.taxonomy} --config_loc {params.dram_config}
```

`--config_loc` points to `config/dram_config.txt`, which holds the paths of DRAM's databases. **Check these paths in your project**, as they are relative to the project folder.

DRAM skips a table if it finds nothing of that kind, for example no tRNAs. The rule then writes an empty file, as the next rules expect all three.

Like several tools in this module, DRAM starts other programs that use `$TMPDIR`, and on the cluster the inherited value points to a place that the container can't see. So the rule sets its own. The comments in the rules of Bakta and DRAM explain this.

`mag_annotate__dram__fix_scaffolds` then repairs the annotation table with `workflow/scripts/fix_annotations.py`, so that the next step can read it.

`mag_annotate__dram__distill` summarizes the annotation, and writes `genome_stats.tsv`, `metabolism_summary.xlsx`, `product.html` and `product.tsv`. DRAM insists on making its own folder, so the rule works in a temporary one again. `mag_annotate__dram` is the target.

### DRAM per assembly

The same three steps, but on the binned contigs of each assembly and without the taxonomy: `mag_annotate__dram_mag__annotate`, `mag_annotate__dram_mag__fix_scaffolds` and `mag_annotate__dram_mag__distill`. `mag_annotate__dram_mags` is the target, and `mag_annotate__dram_mag` asks for the same under the name that the rules have. The results are in `results/mag_annotate/dram_mags/{assembly_id}/`.

DRAM drops contigs under 2,500 bp, and it stops with an error if none is left. That happens for an assembly without bins, which has an empty file after MAGScoT (@sec-module-assemble). The rule counts the contigs first, and if there is nothing for DRAM, it writes a `WARNING` to `annotate_{assembly_id}.log` and leaves all tables of this assembly empty.

Why both? The catalogue holds one genome per species over all samples. The per-assembly view keeps what each assembly found, also for genomes that were dropped by dRep.

### `mag_annotate__camper__annotate`

CAMPER looks for genes of the metabolism of polyphenols. It uses the genes from DRAM. The rule first copies the database to fast storage, and runs two steps:

```bash
camper_annotate -i {input.genes} -o "$tmpdir" --threads {threads} \
                --camper_fa_db_loc "$tmp_db_dir/CAMPER_blast.faa" \
                --camper_fa_db_cutoffs_loc "$tmp_db_dir/CAMPER_blast_scores.tsv" \
                --camper_hmm_loc "$tmp_db_dir/CAMPER.hmm" \
                --camper_hmm_cutoffs_loc "$tmp_db_dir/CAMPER_hmm_scores.tsv"
camper_distill  -a "$tmpdir/annotations.tsv" -o {output.distill} \
                --camper_distillate "$tmp_db_dir/CAMPER_distillate.tsv"
```

The copy of the database, the working folder and a folder for the temporary files of HMMER and DIAMOND are all made with `job_tmp` (@sec-pipeline-patterns), so nothing of them stays after the job, however it ends.

`mag_annotate__camper` is the target.

### Bakta

`mag_annotate__bakta__run` annotates the catalogue, which it sees as one genome. The catalogue is a mixture of species, and for that Bakta has `--meta`: it then finds genes with its model for metagenomes, where it otherwise trains one model on all contigs together. `mag_annotate: bakta: meta: True` in `params.yaml` adds it to both Bakta rules (the function `bakta_options`; Bakta 1.9.3 of the image has it, and says that it "only affects CDS prediction"). The default is `False`, so that the genes of a project don't change with an update of the pipeline, and its options stay as they were, so that Snakemake doesn't run Bakta again. For a new project, consider `True`. `--meta` leaves the plot out by itself.

```bash
bakta --db {params.db} --force --verbose \
      --output {params.out_dir} --prefix bakta --threads {threads} \
      {params.options} {input.contigs}
```

| Option | Default | Meaning |
|--------|---------|---------|
| `mag_annotate: bakta: meta` | `False` | `True` gives Bakta `--meta`, its model for metagenomes |
| `mag_annotate: bakta: additional_options` | `--skip-crispr --skip-plot` | Skip the search for CRISPR arrays and the circular plot |

`mag_annotate__bakta_mags__run` does the same for the binned contigs of each assembly. They come straight from MAGScoT, so they aren't dereplicated. `mag_annotate__bakta_mags` is the target.

Bakta stops with "input file contains no valid contigs" if an assembly has no bins. That's a result and not a problem, so the rule doesn't start Bakta then. It writes a `WARNING` to the log, a `.tsv` with only the header, and an empty `.faa`.

Bakta always writes a log of its own, `<prefix>.log` in its output folder, and overwrites a file of that name. So the logs of the two rules are `bakta.run.log` and `bakta_{assembly_id}.run.log`, and Bakta's own log is next to them. Until version 0.6 both had the same name, and the rule's messages were lost.

### `mag_annotate__eggnog`

```bash
emapper.py -m diamond --data_dir {params.tmp_dir} \
           --itype metagenome --genepred prodigal \
           --dbmem --no_file_comments \
           --cpu {threads} -i {input.contigs} \
           --output_dir {params.out_dir} -o {params.prefix}
```

The rule first copies the database to `tmp_storage`, into a folder of the job's own, if `copy_dbs` is on and it fits. `--dbmem` loads eggNOG's annotation database into memory, and `--itype metagenome --genepred prodigal` makes eggNOG-mapper predict the genes itself.

This one call does both steps that @sec-tool-eggnog explains, the search for orthologs and the annotation, so the result is in `eggnog.emapper.annotations`. Before version 0.4.74, the rule had `--no_annot`, and it stopped after the search, so the genomes got no functional annotation.

The log of this rule is marked `protected()` and lies inside the output folder. So to run it again, you have to remove that folder, and you may need to do this with `rm -rf` as the file is read-only.

### `mag_annotate__proteinortho`

```bash
job_tmp work {params.outdir}/work.XXXXXX
[...]
( cd "$work"; proteinortho "${{with_proteins[@]}}" -cpus={threads} -project=proteinortho )
mv "$work"/proteinortho.* {params.outdir}/
```

This compares the proteins of all assemblies from Bakta. Assemblies without proteins, such as those without bins, are left out, and the log names them. Proteinortho needs at least two to compare. If there are fewer, the rule writes a table with only a header, and a `WARNING` in the log. Proteinortho writes its results and many temporary files to the current folder. So it runs in a folder of the job's own with links to the protein files, and only its results are moved to their place. Until version 0.6 it ran in the project folder, where two jobs of two projects, or a failed attempt, could leave files behind.

## One table for all genomes: `mag_annotate__summary__table`

The results above are in different folders and name the genomes in different ways. `workflow/scripts/mag_summary.py` joins them into `results/mag_annotate/summary/mags.tsv`, with one line per genome of the catalogue:

| Columns | From |
|---------|------|
| `genome`, `assembly_id`, `bin_id` | The name of the genome, which holds the assembly and the bin |
| `size_bp`, `contigs`, `n50_bp`, `gc_percent` | Counted in the FASTA file of the genome |
| `completeness`, `contamination` | CheckM2 |
| `quality` | `High` for at least 90% completeness and less than 5% contamination, `Medium` for at least 50% and less than 10%, else `Low`. These are the limits of the report |
| `classification`, `domain` to `species` | GTDB-Tk, whole and by rank |
| `rrna_5s`, `rrna_16s`, `rrna_23s`, `trnas` | DRAM's `genome_stats.tsv` |

`NA` stands for a value that a tool didn't give. The class `quality` uses completeness and contamination only. The MIMAG standard asks for the rRNA genes and at least 18 tRNAs as well for a high-quality draft, and the columns for that are next to it. The script stops if CheckM2 has no line for a genome, as the tables then don't belong to this catalogue.

The target is `mag_annotate__summary`, and `mag_annotate` asks for it too. This table is new in version 0.7.

## What to look at after a run

Start with `summary/mags.tsv`, which has one line per genome to sort and filter. Its numbers come from these:

1. **CheckM2:** how many genomes reach at least 90% completeness and at most 5% contamination? These are the usual marks of a high-quality draft, and at least 50% and at most 10% those of a medium-quality one.
2. **GTDB-Tk:** which groups are there, and do they fit the habitat? Are some classified only up to the family or the genus? These may be new species.
3. **DRAM:** `product.html` gives you the overview of what your genomes can do.

## Real output

@sec-tutorial-mag-annotate goes through the real output of this module, and how to read it.

## Summary

- Run CheckM2 first, and use it to decide which genomes to trust.
- GTDB-Tk and PhyloPhlAn give the taxonomy, DRAM, CAMPER, Bakta and eggNOG-mapper the function.
- Many rules work in a temporary folder, because the tools insist on creating their own.
- Some rules run on the catalogue, and others per assembly.
- `results/mag_annotate/summary/mags.tsv` has quality, taxonomy and RNA genes of every genome in one table.
- An assembly without bins gets empty results from Bakta and DRAM, and `mag_annotate__proteinortho__run` leaves it out.
- `mag_annotate__proteinortho__run` needs at least two assemblies with proteins to find anything.
