# Demo runs

Fixed public datasets that go through the whole pipeline. Use them to see every step and every result before you have data of your own,
and to try a change of the pipeline, of the databases or of the cluster on something known.

| Demo | Data | Download | What it shows |
|------|------|----------|---------------|
| [`rumen`](rumen/README.md) | Three cow rumen metagenomes, the first 10 million read pairs of each | 3.6 GB | A very diverse community with many unknown members, and the removal of host reads. The tutorial of the handbook in `book/` uses these samples |
| [`kombucha`](kombucha/README.md) | Six kombucha metagenomes, whole runs, 21 million read pairs together | 3.1 GB | A simple community of yeasts and acetic acid bacteria. A yeast has up to half of the reads, so the module `eukaryote` has something to find. Needs no host genomes |

```bash
python3 workflow/scripts/setup_demo.py --list --demo kombucha
python3 workflow/scripts/setup_demo.py \
    --demo kombucha \
    --project /scratch/project_XXXXXXX/MetaG_demo_kombucha \
    --account project_XXXXXXX \
    --resources /scratch/project_XXXXXXX/RESOURCES/resources
```

The first command shows what would be downloaded, and how to cite the data. The second one makes the project folder as for any project,
downloads the reads on the computer where you call it, so on a login node, checks them, and writes the sample sheet and the settings of
the demo. It starts nothing: it ends with the commands to go on with. If a download breaks, call it again with the same folder.

**In Snakekeeper**, the button **Demo** of this pipeline does all of this, downloads the databases too, and starts the run when everything
is there. You choose the demo and what of it to run there. By hand, `--run <name>` prepares one of the runs in `runs.tsv` of the demo, and
`--databases` downloads what is missing of its databases.

Each folder has its own README.md, which says what the data are, how to cite them, and what to expect.

Which one to take: `kombucha` for a first try, as it has fewer reads, a community that is easy to assemble, and needs no host genomes.
`rumen` to follow the tutorial, and to see what a hard sample looks like. Snakebite-MetaFungi, which looks for the fungi in a finished
project of this pipeline, has a demo on each of the two.
