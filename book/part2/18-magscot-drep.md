# MAGScoT {#sec-tool-magscot}

## What it does

MAGScoT takes the bins of several binners, scores them by marker genes, and builds the best possible set of bins out of them. So it refines rather than bins. DAS Tool, MetaWRAP's refinement module and Binette (@sec-tool-binette) are tools of the same kind. It is the default refiner of this pipeline.

## How it works

**Scoring.** Each bin gets an estimate of completeness and contamination from single-copy marker genes. These are the marker sets of GTDB release 207: 120 for Bacteria and 53 for Archaea. If a bin has most of the markers, it's complete. If it has some markers twice, it's contaminated. These go into one score, with three weights you can set:

| Option | Default |
|--------|---------|
| `-a`, `--score_a` | 1 |
| `-b`, `--score_b` | 0.5 |
| `-c`, `--score_c` | 0.5 |

**Merging.** MAGScoT also makes new candidates: if bins from different binners share many markers, then it builds combined bins from them. `--n_iterations` says how many rounds of this it does, and `--skip_merge_bins` turns it off.

**Selecting.** It then goes down the list: it takes the best bin, removes its contigs from all other bins, computes the scores again, and takes the next. Each contig ends up in at most one bin. It stops when no bin reaches the minimum completeness (`-t`).

## Input

| Option | Content | Columns |
|--------|---------|---------|
| `-i` | Which contig is in which bin | Bin, contig, name of the binner. No header |
| `--hmm` | Marker gene hits | Gene, marker, E-value |

The gene name must be the contig name plus `_` and a number, as Prodigal writes it.

## Output

| File | Content |
|------|---------|
| `<out>.refined.out` | The final bins, with their scores |
| `<out>.refined.contig_to_bin.out` | Which contig is in which final bin |
| `<out>.scores.out` | Scores of all bins of all binners |
| `<out>.gtdb_rel207_bac120.out`, `<out>.gtdb_rel207_ar53.out` | Marker counts of the bins |

The file `scores.out` lets you see which binner did best on your data.

## When to use it

Use it after running several binners, as a step before dereplication. It's light on time and memory.

It only knows about Bacteria and Archaea, since the marker genes are theirs. This also means that eukaryotic bins disappear in this step, as they don't have these markers. See @sec-module-eukaryote.

## In this pipeline

Six rules prepare and run it, as @sec-module-assemble shows. The script comes with the pipeline, in `workflow/scripts/MAGScoT/`, under its GPL-3 licence.

Two settings are worth a look:

- `threshold` is 0.5, so bins that are at least 50% complete can pass. This is the default of the tool.
- `extra` holds `--n_iter=1`, which R's option parser takes as `--n_iterations=1`. So there's one round of merging, while the default is 2. The setting comes from a mistake in the original MAGScoT: it stops with an error in `left_join()` in a round in which no two bins overlap enough to be merged. On the small real data of @sec-tutorial, this happened in the second round. Up to version 0.6, the rule took this for "no viable bins", so `ERR2019410` silently lost its bin, and dRep failed later, as a single genome was left. The error can come in the first round too, where the setting doesn't help. Since version 0.9.4, the pipeline's copy of MAGScoT ends the merging in such a round and goes on with the bins it has, so both one and two rounds are safe.

If no binner found a bin, or no marker gene was found, the rule doesn't start MAGScoT and writes a warning. MAGScoT itself ends without an error in the cases where it has nothing to refine, and only says so: no bin reaches the threshold, the bins come from one binner only, or there are fewer contigs than bins. The rule looks for these messages when the refined table is missing, and then writes empty tables with a `WARNING` in its log that names the reason. A crash of MAGScoT, or a table that it refuses with "Aborting execution", stops the rule. Until version 0.6 the rule accepted every failure and went on with empty tables, which hid real errors.

## On real data

@sec-tutorial-assemble shows real output of this tool, and how to read it.

## Pitfalls

- **Names.** The contig names must match exactly between the files. The pipeline's `bin_NA@contig_…` format takes care of this.
- **Few bins.** On a small test data set, there may be no bins that pass. That isn't an error.
- **Missed markers.** Organisms with reduced genomes, such as CPR bacteria, lack some markers, so they look incomplete.

## Reference

Rühlemann MC, Wacker EM, Ellinghaus D, Franke A (2022). MAGScoT: a fast, lightweight and accurate bin-refinement tool. *Bioinformatics*. <https://doi.org/10.1093/bioinformatics/btac694>

# Binette {#sec-tool-binette}

## What it does

Binette does the same job as MAGScoT: it makes one set of bins out of those of several binners. It judges the bins with CheckM2 instead of a list of marker genes. It's a faster successor of the refinement module of MetaWRAP.

## How it works

1. **Candidates.** It compares the bins of all binners. From those that overlap, it makes new ones: what they have in common, what is in one and not in the other, and all of it together.
2. **Quality.** It searches the proteins of the contigs in the database of CheckM2 with DIAMOND, once for all bins. CheckM2 then estimates completeness and contamination of every candidate from this.
3. **Selection.** Each bin gets a score, completeness minus twice the contamination. Binette takes the best one, drops all candidates that share a contig with it, and goes on with the next.

## Input

| Option | Content |
|--------|---------|
| `--contig2bin_tables` | One table per binner: contig and bin, no header |
| `--contigs` | The contigs |
| `--proteins` | Proteins, named as Prodigal does. Without them, Binette predicts them itself |
| `--checkm2_db` | The database of CheckM2 |
| `--min_completeness`, `--max_contamination` | The limits for a bin, in percent. The defaults are 40 and 10 |
| `--contamination_weight` | How much contamination counts in the score. The default is 2 |

## Output

| File | Content |
|------|---------|
| `final_contig_to_bin.tsv` | Which contig is in which final bin, without a header |
| `final_bins_quality_reports.tsv` | Quality, size and origin of the final bins. The origin is a binner, or `binette` for a bin that Binette made |
| `input_bins_quality_reports/` | The same for the bins of each binner, which shows which binner did best |

## When to use it

Choose it if you judge your MAGs by CheckM2 anyway, as the bins are then selected by the same measure. CheckM2 copes better than marker genes with lineages that have small genomes or few relatives in the databases. It drops contaminated bins early, by default over 10%.

MAGScoT is lighter, as it needs no large database. Like MAGScoT, Binette is for Bacteria and Archaea, so eukaryotic bins disappear here too, see @sec-module-eukaryote.

## In this pipeline

`refiner: "binette"` in `config.yaml` chooses it, and MAGScoT then doesn't run. The rules are `assemble__binette__run` and `assemble__binette__label_contigs`, which @sec-module-assemble shows with their settings. It has its own container, `binette`, with a CheckM2 of its own (1.1.0). The CheckM2 of `mag_annotate` is 1.0.2, so its numbers for the same genome can differ a little.

It was tried on the co-assembly of @sec-tutorial with the real Binette, and a small stand-in for the database, which was too large for that computer. This shows that the rules work, but its numbers mean nothing, so the book doesn't show them.

## Pitfalls

- **Memory.** DIAMOND needs a lot of it for the database. `--low_mem` in `extra` reduces this.
- **No bins.** With the default limits, a poor assembly may have no bin that is good enough. The rule then writes empty tables and a warning.
- **Another set of bins.** The two refiners give different MAGs. Decide before you interpret the results, and name the one you used.

## Reference

Mainguy J, Hoede C (2024). Binette: a fast and accurate bin refinement tool to construct high quality Metagenome Assembled Genomes. *Journal of Open Source Software*. <https://doi.org/10.21105/joss.06782>

# dRep {#sec-tool-drep}

## What it does

dRep reduces a set of genomes to one representative per species, or per another chosen level of similarity. Several assemblies usually recover the same organism again and again. If you were to map reads to all of these copies, the reads would spread randomly among them, and this would ruin your quantification. So a catalogue should hold only one of them, and this is called dereplication.

## How it works

Comparing all genomes with each other exactly would take too long, so dRep does it in two steps.

1. **Filter.** Genomes that fail the length, completeness or contamination limits are removed. It uses CheckM for the estimates, unless you provide values through `--genomeInfo`.
2. **Primary clustering.** A very quick method (Mash) groups the genomes at a low threshold, by default 90% (`-pa`).
3. **Secondary clustering.** Inside each group, a more accurate method compares the genomes (by default fastANI) and groups them at the final threshold, by default 95% (`-sa`). They also need to align over a minimum share of their length, set by `-nc`.
4. **Choosing the winner.** For each final cluster, the genome with the best score is kept. The score combines completeness, contamination, N50 and size.

## Input

Genomes in FASTA format, with one file per genome (`-g`).

## Output

All of these are in the working directory, which is the first argument:

| Path | Content |
|------|---------|
| `dereplicated_genomes/` | The chosen genomes |
| `data_tables/Widb.csv` | The winners with their scores |
| `data_tables/Cdb.csv` | Which genome is in which cluster |
| `data_tables/Mdb.csv`, `Ndb.csv` | All pairwise comparisons of both steps |
| `data_tables/genomeInfo.csv` | Quality of all genomes |
| `figures/` | Plots of the clusters and the scores |
| `log/` | Logs |

## When to use it

Use it each time you combine genomes from several assemblies. The threshold depends on your question: 95% for one genome per species, which is the usual choice, and 98% or 99% for strains. Be aware that a too high threshold brings back the problem of reads spreading between very similar genomes.

## In this pipeline

The rule `assemble__drep__run`, explained in @sec-module-assemble, reads the single bins made by `assemble__drep__split_bins`. It uses these options:

| Option in dRep | Key in `params.yaml` | Value |
|-----------|-----|-----|
| `-comp` | `completeness` | 50 |
| `-con` | `contamination` | 50 |
| `-pa` | `P_ani` | 0.9 |
| `-sa` | `S_ani` | 0.95 |
| `-nc` | `nc` | 0.1 |

Note `-con 50`. dRep's own default is 25, and a genome with up to 50% contamination can get through this filter. The limit is permissive on purpose, and quality filtering is left to you, based on CheckM2, in @sec-tool-checkm2.

The container `hrp_assemble` holds CheckM with its reference data, so dRep can run it without a separate database.

## On real data

@sec-tutorial-assemble shows real output of this tool, and how to read it.

## Pitfalls

- **A single genome.** dRep can't cluster one genome: its run ends with `ValueError: The number of observations cannot be determined on an empty distance matrix`. A real project has more bins than that, but a small test can run into it, as @sec-tutorial shows.
- **CheckM needs a lot of memory.** Its step with `pplacer` needs tens of GB. If it fails, dRep prints `!!! checkM failed !!!`, but it **still exits with 0** and leaves no genomes. So the rule checks for this and stops with a clear message.
- **Hard to resume.** dRep won't start in a folder with old results, and the rule removes them first.
- **The time of CheckM.** Most of the run time may be in CheckM, and not the comparison. Giving it results through `--genomeInfo` avoids this. You could add that through `extra`.
- **The name of the winner.** The file names are kept, so you can see which assembly each winner came from.

## Reference

Olm MR, Brown CT, Brooks B, Banfield JF (2017). dRep: a tool for fast and accurate genomic comparisons that enables improved genome recovery from metagenomes through de-replication. *The ISME Journal*. <https://doi.org/10.1038/ismej.2017.126>
