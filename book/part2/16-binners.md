# Binning: the idea {#sec-tool-binning-idea}

After assembly, you have contigs from many organisms, all mixed. Binning sorts them into groups, one per organism, without knowing in advance which organisms there are. It relies on two signals.

**Composition.** Each genome has a typical pattern of short words. The frequency of the four-letter words (tetranucleotides) is rather stable along a genome, and it differs between genomes. This works on contigs of a few kilobases, but it's weak on shorter ones. It also can't separate close relatives well.

**Abundance.** All contigs of a genome come from the same cells, so they should have about the same coverage in a sample. An organism that's abundant in one sample and rare in another shows this pattern on all of its contigs. With many samples, this signal is very strong, as two organisms rarely follow exactly the same pattern.

This is why **the number of samples mapped to an assembly matters so much**. With one sample, you have one coverage value per contig, and organisms with the same abundance can't be told apart. With a co-assembly of several samples, you have many values.

## What can go wrong

- **Contamination:** a bin holds contigs of different organisms.
- **Fragmentation:** one genome ends up in several bins.
- **Missing parts:** mobile elements and islands often have an unusual composition and coverage, so they stay out of the bin they belong to. Even a very good MAG usually lacks them.
- **Unbinned contigs:** many contigs, particularly short ones, aren't in any bin.

Each binner makes different mistakes. That's the reason the pipeline runs three, or four with SemiBin2, and uses MAGScoT or Binette to combine the results.

# CONCOCT {#sec-tool-concoct}

## What it does

CONCOCT clusters contigs by composition and coverage, using a statistical model. It's the first of the binners of this pipeline.

## How it works

It first cuts long contigs into pieces of 10 kb. In this way, a long contig gets more weight, and pieces of one contig can even be compared with each other.

For each piece, it computes the k-mer frequencies and the coverage in each sample. It reduces this to a few dimensions with a principal component analysis. Then it fits a Gaussian mixture model, with an upper limit of clusters. By default, this limit is 400.

Finally, each contig goes to the cluster that got most of its pieces.

## Input

| Tool | Input |
|------|-------|
| `cut_up_fasta.py` | The contigs |
| `concoct_coverage_table.py` | The pieces as a BED file, and sorted, indexed BAM files |
| `concoct` | The pieces (`--composition_file`) and the coverage table (`--coverage_file`) |
| `merge_cutup_clustering.py` | The clustering of the pieces |
| `extract_fasta_bins.py` | The contigs and the merged clustering |

## Output

| File | Content |
|------|---------|
| `clustering_gt1000.csv` | Which cluster each piece went to, for contigs of at least 1000 bases |
| `clustering_merged.csv` | The same for whole contigs |
| `<n>.fa` | One FASTA file per bin |

## When to use it

Use it as one voice among several. It tends to work best with many samples, and it needs them more than others do. On its own, it can split genomes into several parts, and that's another reason for following it with a refinement step.

## In this pipeline

The rule `assemble__concoct__run` follows the steps of the manual, as @sec-module-assemble describes, and it keeps only the bins. It has its own container, `hrp_concoct`.

The rule uses the default settings of CONCOCT, and it doesn't filter bins by size. Small bins are filtered out later on, by MAGScoT.

## On real data

@sec-tutorial-assemble shows real output of this tool, and how to read it.

## Pitfalls

- **Few samples.** With a single sample, the coverage signal is nearly useless.
- **Memory.** The size of the matrix grows with the number of contigs and samples.
- **Many small bins.** That's expected, and it's no reason for concern, as long as a refinement step follows.
- **Too few contigs.** If fewer than two pieces have 1,000 bp or more, CONCOCT stops with "Not enough contigs pass the threshold filter". The rule takes this as "no bins" for this assembly and goes on.

## Reference

Alneberg J, et al. (2014). Binning metagenomic contigs by coverage and composition. *Nature Methods*. <https://doi.org/10.1038/nmeth.3103>

# MaxBin2 {#sec-tool-maxbin2}

## What it does

MaxBin2 assigns contigs to bins with an iterative statistical method. Unlike the others, it first estimates how many genomes there are by using marker genes.

## How it works

1. It looks for 107 single-copy marker genes on the contigs, using FragGeneScan and HMMER. Their counts tell it about how many genomes to expect, and contigs with these genes become the starting points.
2. It runs an expectation-maximization algorithm: from the current guess, it computes for each contig how likely it is to belong to each bin, by tetranucleotide frequencies and coverage. Then it updates the bins, and it repeats this.

## Input

| Option | Content |
|--------|---------|
| `-contig` | The contigs |
| `-abund` | A table with contig name and abundance. For several samples, use `-abund2`, `-abund3`, and so on, or `-abund_list` |
| `-out` | The prefix of the output |
| `-min_contig_length` | Ignore shorter contigs. The default is 1000 |

## Output

| File | Content |
|------|---------|
| `<out>.001.fasta` and so on | The bins |
| `<out>.summary` | Completeness and size of each bin |
| `<out>.noclass` | Contigs that didn't fit any bin |
| `<out>.tooshort` | Contigs that were too short |
| `<out>.log` | The log |

## When to use it

Use it as one voice among several, particularly if you have few samples, since it's less dependent on many of them. Its choice of the number of bins is sound, but it finds only prokaryotes, because of the marker genes.

## In this pipeline

The rule `assemble__maxbin2__run`, which @sec-module-assemble shows in detail, gives it a single abundance file, even with several libraries. The abundance comes from `samtools coverage`, by adding up over all libraries:

```bash
samtools coverage {input.alignments} | sed '/^#/d' | cut -f 1,7 > {output}/maxbin2.coverage
```

There are two things to note here. First, column 7 is the mean depth, which is the abundance that MaxBin2 asks for. Before version 0.4.74, this rule used column 5, the number of covered bases, so a longer contig got a higher value. And second, as all libraries are summed up, MaxBin2 doesn't get the differences between samples, which is its strongest signal.

The rest of the rule renames the bins to `.fa` and compresses them. Other files of MaxBin2 are removed.

## On real data

@sec-tutorial-assemble shows real output of this tool, and how to read it.

## Pitfalls

- **Few marker genes.** With a small assembly, it may find too few marker genes to start, and it then stops with "the dataset cannot be binned". On small test data, this is what to expect. The rule takes this as "no bins" for this assembly and goes on, and also when no contig is long enough. Before version 0.6.6, this stopped the pipeline.
- **Long run time.** On large assemblies, MaxBin2 can be slower than CONCOCT and MetaBAT2.
- **Jobs at the same time.** MaxBin2 writes a file named after the current second into the folder it runs in. Two runs that start in the same second in the same folder get in each other's way, and one stops with "Cannot run Bowtie2" (or FragGeneScan, or HMMER3), and with exit code 0. So the rule runs each job in its own folder. Before version 0.6.7, this happened in the project folder.

## Reference

Wu YW, Simmons BA, Singer SW (2016). MaxBin 2.0: an automated binning algorithm to recover genomes from multiple metagenomic datasets. *Bioinformatics*. <https://doi.org/10.1093/bioinformatics/btv638>

# MetaBAT2 {#sec-tool-metabat2}

## What it does

MetaBAT2 bins contigs by tetranucleotide frequencies and abundance, using a graph. It's fast, it needs few settings, and it's one of the most widely used binners.

## How it works

For every pair of contigs, it computes a score of how alike they are, in composition and in abundance. It then treats the contigs as nodes of a graph, with these scores on the edges, and it partitions this graph into groups. Contigs that aren't placed at first are added later, by looking at their neighbors. It adapts the weights automatically, which is why it hardly needs any tuning.

## Input

| Tool | Input |
|------|-------|
| `jgi_summarize_bam_contig_depths` | Sorted BAM files |
| `metabat2` | The contigs (`-i`) and the depth table (`-a`) |

## Output

| File | Content |
|------|---------|
| Depth table | One line per contig: name, length, total depth, and a mean and variance per library |
| `<o>.1.fa` and so on | The bins |

## When to use it

Use it nearly always. It's a good default, and on its own, it often gives the largest number of good bins. It makes use of many samples, but it also works with one.

## In this pipeline

The rule `assemble__metabat2__run` makes BAM files, computes the depths and runs:

```bash
metabat2 -i {input.contigs} -a "$depth" -o {output}/bin -m {params.min_contig} -t {threads} -v
```

`-m 1500` is the smallest value MetaBAT2 accepts. Also note that MetaBAT2 drops bins smaller than 200 kb by default, and it doesn't report unbinned contigs.

## On real data

@sec-tutorial-assemble shows real output of this tool, and how to read it.

## Pitfalls

- **`jgi_summarize_bam_contig_depths` needs sorted BAM files.** The mapping rule sorts them.
- **No bins.** On a small or poor assembly, it can produce nothing at all without any error, and this is a valid result. Look at the log.
- **Differences between runs.** A random seed influences the result. `--seed` makes runs repeatable.

## Reference

Kang DD, et al. (2019). MetaBAT 2: an adaptive binning algorithm for robust and efficient genome reconstruction from metagenome assemblies. *PeerJ*. <https://doi.org/10.7717/peerj.7359>

# SemiBin2 {#sec-tool-semibin2}

## What it does

SemiBin2 bins contigs with a neural network. For each assembly, it learns which contigs look as if they belong together, and it needs no reference genomes for this. In this pipeline, it's a fourth binner that you can switch on.

## How it works

1. It computes the frequencies of four-letter words and the coverage of each contig.
2. It cuts long contigs into two halves. The halves of one contig must belong together, while two random contigs of a metagenome hardly ever do. From many such pairs, a network learns to place contigs of the same genome close to each other. This is called self-supervised learning, as the data supply their own answers.
3. It builds a graph of the contigs, with the learned distances on its edges, and splits it into groups.
4. It looks for single-copy marker genes in the bins. A bin that has several copies of them is split again.

With five or more libraries, the coverage goes into the network too. With fewer, it only counts when the groups are made.

## Input

| Option | Content |
|--------|---------|
| `-i` | The contigs |
| `-b` | One sorted BAM file per library |
| `--environment` | One of the models that come with SemiBin2, instead of training. Only for a single library |
| `--min-len` | Ignore shorter contigs |
| `--minfasta-kbs` | The smallest bin, in kilobases. The default is 200 |
| `--random-seed` | A fixed start, so that a second run gives the same bins |

## Output

| File | Content |
|------|---------|
| `output_bins/SemiBin_<n>.fa.gz` | The bins |
| `contig_bins.tsv` | Which contig went to which bin |
| `recluster_bins_info.tsv` | Size and N50 of each bin |
| `model.pt` | The trained model |

## When to use it

Use it for new projects, next to the others. It sees patterns that the statistical models of the other binners don't have, so the refiner gets more candidates to choose from. It's no replacement for them, as a refiner needs several opinions.

The ready-made models save the training, but they fit only their own habitat, and there's none for the rumen. `global` was trained on samples of all habitats.

## In this pipeline

The rule `assemble__semibin2__run` runs `single_easy_bin`, which does all steps for one assembly, on the CPU. @sec-module-assemble shows the command and the settings. SemiBin2 has its own container, `semibin2`, and its bins count only with `assemble: semibin2: run: "True"` in `params.yaml`.

It was tried on the two small assemblies of @sec-tutorial, on a computer that has to emulate the processor of the containers. With the model `global`, the single sample gave two bins, with 67% of its bases. After a training of one round instead of 15, the co-assembly gave three, with 59%. A full training hasn't been run there.

## Pitfalls

- **Time.** The training takes a similar time for small and large assemblies, as it always uses very many pairs of contigs.
- **Too few contigs.** SemiBin2 stops if an assembly has fewer than four contigs that are long enough. The rule takes this as "no bins" for this assembly and goes on.
- **Small bins.** Bins under 200 kb aren't written, as with MetaBAT2.
- **Rights.** Only the owner can read the bins that SemiBin2 writes. The rule corrects this.

## Reference

Pan S, Zhao XM, Coelho LP (2023). SemiBin2: self-supervised contrastive learning leads to better MAGs for short- and long-read sequencing. *Bioinformatics*. <https://doi.org/10.1093/bioinformatics/btad209>
