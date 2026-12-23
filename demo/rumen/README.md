# Demo run: rumen

Three cow rumen metagenomes that go through the whole pipeline. Use them to see every step and every result before you have data of your
own, and to try a change of the pipeline, of the databases or of the cluster on something known. The other demo of this pipeline is
[`kombucha`](../kombucha/README.md).

```bash
python3 workflow/scripts/setup_demo.py --list --demo rumen
python3 workflow/scripts/setup_demo.py \
    --demo rumen \
    --project /scratch/project_XXXXXXX/MetaG_demo \
    --account project_XXXXXXX \
    --resources /scratch/project_XXXXXXX/RESOURCES/resources
```

The first command shows what would be downloaded. The second one makes the project folder as for any project, downloads the reads on the
computer where you call it, so on a login node, checks them, and writes the sample sheet. It starts nothing: it ends with the commands to go on with.
If a download breaks, call it again with the same folder.

**In Snakekeeper**, the button **Demo** of this pipeline does all of this, downloads the databases too, and starts the run when everything
is there. It offers the runs of `runs.tsv`: `core` and `all`. By hand, `--run <name>` prepares one of them. `--databases` downloads what is
missing of the databases in `databases.tsv`, for the run that you chose.

## The data

Three cow rumen metagenomes of the Ruminomics project, from the European Nucleotide Archive (ENA), study
[PRJEB21508](https://www.ebi.ac.uk/ena/browser/view/PRJEB21508): "Ruminomics EU Project: Deep metagenome sequencing of European cows rumen samples".
The study has the rumen metagenomes of 60 dairy cows from Italy, Sweden, Finland and the United Kingdom, which were chosen from 1,000 cows by
their methane emissions. The demo takes three of the cows from the United Kingdom:

| Run | Sample | Read pairs in the run | Bases | In the demo |
|-----|--------|-----------------------|-------|-------------|
| [ERR2019410](https://www.ebi.ac.uk/ena/browser/view/ERR2019410) | UK54 | 60,740,071 | 12.3 Gb | the first 10 million pairs |
| [ERR2019412](https://www.ebi.ac.uk/ena/browser/view/ERR2019412) | UK7 | 69,876,338 | 14.1 Gb | the first 10 million pairs |
| [ERR2019415](https://www.ebi.ac.uk/ena/browser/view/ERR2019415) | UK8 | 77,030,215 | 15.6 Gb | the first 10 million pairs |

Illumina HiSeq 2000, 2 x 101 bases. The six files have 25 GB at ENA. The script stops each download after the first 10 million records, which
is about 0.6 GB per file, and compares their checksum with the one in `files.tsv`. These are the first reads of each file and not a random
sample. Each sample gets its own assembly, and all three go into one co-assembly called `coasm`, so there are four assemblies.

Rumen samples are a good example, and a hard one: the community is very diverse, and many of its members aren't in the databases. So there are
many unclassified reads and a modest assembly. That is what real data look like.

## Cite the data

If you show results of this demo, cite the data and not only the pipeline:

- Parco Tecnologico Padano (2019). Ruminomics EU Project: Deep metagenome sequencing of European cows rumen samples. European Nucleotide
  Archive, study PRJEB21508 (ERP023766), runs ERR2019410, ERR2019412 and ERR2019415. https://www.ebi.ac.uk/ena/browser/view/PRJEB21508
- The cows that these samples were chosen from are described in: Wallace RJ, Sasson G, Garnsworthy PC, et al. (2019). A heritable subset of
  the core rumen microbiome dictates dairy cow productivity and emissions. Science Advances 5(7): eaav8391. https://doi.org/10.1126/sciadv.aav8391

ENA names no publication for the study, and the paper above reports the amplicon data of the 1,000 cows, not these metagenomes. So the
accession is the citation of the reads, and the paper is the one for where they come from. Data in ENA can be used without restrictions,
see https://www.ebi.ac.uk/ena/browser/about/data-reuse .

## What you need

- The databases and host genomes of `config/features.yaml`. With `--databases`, the script downloads those of the chosen run that aren't
  there: about 52 GB for `core`, and 1,090 GB for `all`, as packed files that need more room when they are unpacked. They go to the folder
  of `--resources`, for all projects that use it, or without it into the project. If you have them, as described in
  `docs/02-Installation.md`, `--resources` links them. The script lists what it doesn't find. For a module that you don't want to run, its
  databases can be missing.
- About 4 GB for the reads, and room for the results of four assemblies.

## Run it

Two runs are prepared. `core` goes from the reads to genomes, with the tools whose databases are small, and leaves out Bakta, DRAM, CAMPER
on the genomes, eggNOG, GTDB-Tk, HUMAnN, Kraken 2 and PhyloPhlAn. It has all that the demo of Snakebite-MetaFungi reads. `all` is the whole
pipeline with the module `eukaryote`. The script prints the command for the one that you chose.

The script prints the commands. The whole pipeline is `bash run_Snakebite-Holoruminant-MetaG.sh`, and one module after the other works too,
for example `bash run_Snakebite-Holoruminant-MetaG.sh reads`, then `preprocess`, and so on. `tests/real_run/` has scripts that also record
such a run.

## What to expect

`Rreports/` gets one PDF for each module. Part IV of the handbook in `book/` is a tutorial on these three samples, which shows the results
and how to read them.

So far these data have gone through the rules with the real tools with 1 million read pairs per sample, on a single computer and with
smaller databases for three tools. That run found one genome per assembly. A whole run of the demo with 10 million pairs on a cluster is
still to come, so there are no expected numbers to compare with yet.

## Limits

Three samples of one kind are no experiment: there are no groups to compare. And 10 million read pairs are a sixth to an eighth of each
sample, so rare organisms are missing and the genomes are fewer and less complete than those of the whole data.
