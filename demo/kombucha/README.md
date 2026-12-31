# Demo run: kombucha

Six kombucha metagenomes that go through the whole pipeline. Use them to see every step and every result before you have data of your own,
and to try a change of the pipeline, of the databases or of the cluster on something known. The other demo of this pipeline is
[`rumen`](../rumen/README.md).

```bash
python3 workflow/scripts/setup_demo.py --list --demo kombucha
python3 workflow/scripts/setup_demo.py \
    --demo kombucha \
    --project /scratch/project_XXXXXXX/MetaG_demo_kombucha \
    --account project_XXXXXXX \
    --resources /scratch/project_XXXXXXX/RESOURCES/resources
```

The first command shows what would be downloaded. The second one makes the project folder as for any project, downloads the reads on the
computer where you call it, so on a login node, checks them, and writes the sample sheet and the setting of the demo. It starts nothing: it
ends with the commands to go on with. If a download breaks, call it again with the same folder.

**In Snakekeeper**, the button **Demo** of this pipeline does all of this, downloads the databases too, and starts the run when everything
is there. It offers the runs of `runs.tsv`: `core` and `all`. By hand, `--run <name>` prepares one of them. `--databases` downloads what is
missing of the databases in `databases.tsv`, for the run that you chose.

## The data

Six metagenomes of kombucha from the European Nucleotide Archive (ENA), study
[PRJNA833075](https://www.ebi.ac.uk/ena/browser/view/PRJNA833075): "Genomic and metagenomic diversity of kombucha tea fermentations", of
Tufts University. Kombucha is sweet tea that a community of yeasts and acetic acid bacteria ferments. For the study, starter cultures were
bought from 22 sellers across the United States, and their DNA was sequenced. ENA has 28 runs of metagenomes for the study. The demo takes
six of them, chosen for their different shares of yeast:

| Run | Sample | Read pairs | Bases | Fungi | Bacteria | The most common species |
|-----|--------|------------|-------|-------|----------|-------------------------|
| [SRR19040808](https://www.ebi.ac.uk/ena/browser/view/SRR19040808) | D | 3,850,611 | 0.97 Gb | 48.6 % | 17.2 % | *Brettanomyces bruxellensis* 48 %, *Komagataeibacter rhaeticus* 5 % |
| [SRR19040832](https://www.ebi.ac.uk/ena/browser/view/SRR19040832) | O | 2,632,166 | 0.66 Gb | 46.7 % | 24.0 % | *B. bruxellensis* 47 %, *K. rhaeticus* 10 % |
| [SRR19040843](https://www.ebi.ac.uk/ena/browser/view/SRR19040843) | MD | 5,459,911 | 1.37 Gb | 34.9 % | 40.7 % | *B. bruxellensis* 35 %, *K. rhaeticus* 9 %, ginger 1.4 % |
| [SRR19040847](https://www.ebi.ac.uk/ena/browser/view/SRR19040847) | LL | 2,830,126 | 0.71 Gb | 19.7 % | 63.3 % | *B. bruxellensis* 20 %, *Komagataeibacter swingsii* 20 %, *K. saccharivorans* 6 % |
| [SRR19040798](https://www.ebi.ac.uk/ena/browser/view/SRR19040798) | LC | 2,812,723 | 0.71 Gb | 9.3 % | 75.2 % | *K. rhaeticus* 10 %, *B. bruxellensis* 9 %, *Acetobacter senegalensis* 4 % |
| [SRR19040851](https://www.ebi.ac.uk/ena/browser/view/SRR19040851) | CQ | 3,499,015 | 0.88 Gb | 5.3 % | 46.7 % | *K. rhaeticus* 30 %, *Saccharomyces cerevisiae* 3.5 %, *Schizosaccharomyces pombe* 1.4 % |

The shares are not results of this pipeline. They are from the quick look at the organisms of each run that the Sequence Read Archive (SRA) at
NCBI publishes, as percent of all read pairs, read on 23 December 2026. That method names only what is close to a genome in its database: it
named 74 to 87 % of the pairs of five of the samples, and 54 % of CQ.

Illumina NextSeq, paired reads. The first 20,000 reads of two of the runs have 116 to 126 bases, and most have 126. The libraries were made
with the NEBNext Ultra II FS kit without a size selection, so many fragments are short: a quarter to a third of these first reads run into the
adapter. All twelve files are taken whole, as ENA has them: 3.1 GB, with 21.1 million read pairs and 5.3 Gb. Each sample gets its own
assembly, and all six go into one co-assembly called `coasm`, so there are seven assemblies.

Why these data: a yeast is a large part of the community here, which the rumen samples of the other demo can't show. The community is simple,
so the genomes are easier to assemble. The runs are small enough to take them whole. And there is no host, so no host genome is needed.

## Cite the data

If you show results of this demo, cite the data and not only the pipeline:

- Landis EA, Fogarty E, Edwards JC, Popa O, Eren AM, Wolfe BE (2022). Microbial diversity and interaction specificity in kombucha tea
  fermentations. mSystems 7(3): e00157-22. https://doi.org/10.1128/msystems.00157-22
- The reads: NCBI Sequence Read Archive, BioProject PRJNA833075, runs SRR19040798, SRR19040808, SRR19040832, SRR19040843, SRR19040847 and
  SRR19040851. https://www.ebi.ac.uk/ena/browser/view/PRJNA833075

The paper names this BioProject for all its metagenomes and genomes, under "Data availability". Data in ENA can be used without restrictions,
see https://www.ebi.ac.uk/ena/browser/about/data-reuse .

## What you need

- The databases of `config/features.yaml`. With `--databases`, the script downloads those of the chosen run that aren't there: about 48 GB
  for `core`, and 1,080 GB for `all`, as packed files that need more room when they are unpacked. They go to the folder of `--resources`,
  for all projects that use it, or without it into the project. If you have them, as described in `docs/02-Installation.md`, `--resources`
  links them. The script lists what it doesn't find. For a module that you don't want to run, its databases can be missing.
- No host genomes. The demo empties `hosts`, see below.
- About 3 GB for the reads, and room for the results of seven assemblies.

The demo changes one setting of the project:

| Setting | Value | Why |
|---------|-------|-----|
| `hosts` in `config/features.yaml` | empty | Kombucha has no host. NCBI's look at the reads finds next to no DNA of the tea plant, and at most 0.02 % of human. Only MD has 1.5 % of plants, nearly all of ginger. So the reads go from fastp straight to the next modules |

## Run it

Two runs are prepared. `core` goes from the reads to genomes, with the tools whose databases are small, and leaves out Bakta, DRAM, CAMPER
on the genomes, eggNOG, GTDB-Tk, HUMAnN, Kraken 2 and PhyloPhlAn. It has all that the demo of Snakebite-MetaFungi reads. `all` is the whole
pipeline with the module `eukaryote`. The script prints the command for the one that you chose.

The script prints the commands. The whole pipeline is `bash run_Snakebite-Holoruminant-MetaG.sh`, and one module after the other works too,
for example `bash run_Snakebite-Holoruminant-MetaG.sh reads`, then `preprocess`, and so on.

The module `eukaryote` isn't part of the whole pipeline, and it is the one that these data are chosen for. It says for each contig whether
it is from a eukaryote, and puts the eukaryotic contigs into bins:

```bash
bash run_Snakebite-Holoruminant-MetaG.sh eukaryote
```

The demo `kombucha` of Snakebite-MetaFungi works on this project, and needs that module too.

## What to expect

**The demo has not been run yet**, not on a cluster and not elsewhere. So there are no expected numbers of this pipeline to compare with. From
the table above, and from a look at the first reads, this is what should come:

- **preprocess**: fastp cuts the adapter off many reads. There is no step for host reads.
- **read_annotate**: mostly *Komagataeibacter*, with other acetic acid bacteria and some lactic acid bacteria. The standard database of
  Kraken 2 has bacteria, archaea, viruses and human, but no fungi. With it, the reads of the yeasts stay unclassified, which is up to half of a
  sample. A database with fungi names them.
- **assemble**: good genomes of the bacteria. The reference genome of *K. rhaeticus* has 3.6 million bases, and its share of the reads gives a
  depth of about 13 to 70 in the five samples that have it at 5 % or more. The yeast doesn't become a genome here: MAGScoT scores the bins with
  genes of bacteria and archaea only.
- **eukaryote**: many contigs of the yeast in D, O and MD, where the 13.2 million bases of the reference genome of *B. bruxellensis* get a
  depth of about 23 to 36. LL has about 11 and LC about 5, so their contigs are shorter and fewer. In CQ, the yeasts have too few reads for
  more than pieces. REMAG should make one bin of the yeast in the samples with enough depth.

The depths are rough: the share of a species times the bases of the sample, over the size of its reference genome.

## Limits

- Six products of one study are no experiment: there are no groups to compare.
- The samples were chosen for their yeast, so they don't say how common yeasts are in kombucha. Of the 28 runs of the study, 13 have less
  than 1 % of fungi in NCBI's look.
- Each product has its own strains. So the co-assembly can be in more pieces than the single assemblies, and it isn't the better one here.
- Without a host step, the few reads of plants stay in, such as the ginger in MD.
- The community is far simpler than soil, rumen or gut. Times, memory and the number of genomes say little about such projects.
