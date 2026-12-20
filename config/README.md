# The configuration

A project gets a copy of this folder, and everything that a user may want to change is here. Nobody has to edit a rule.

| File | What it is for | Who changes it |
|------|----------------|----------------|
| `config.yaml` | The paths of the other files, the folder of the pipeline, the storage for temporary files and database copies, the assembler, the level of compression, and the resource sets (`resource_sets`): named amounts of time, memory and cores | Every project: `pipeline_folder`. A new cluster: the resource sets |
| `samples.tsv` | The sample sheet: one line per library, with its read files, adapters and assemblies | Every project. `workflow/scripts/createSampleSheet.sh` writes a first version |
| `features.yaml` | The host genomes, in the order in which their reads are removed, and the path of every database | Every project: the hosts. A new cluster: the paths |
| `params.yaml` | The options of the tools. A setting that changes the numbers of an analysis keeps the numbers of earlier versions by default, and its comment names the value we would take for a new project | When an analysis needs it |
| `escalation.yaml` | Which resource sets a rule gets, one line per rule. A failed job is submitted again with the next set of its line | When a rule needs more, or less. The reports of the modules suggest lines |
| `.docker.yml` | The container image of every tool | Only with a new version of a tool |
| `dram_config.txt` | Where DRAM finds its databases | A new cluster |
| `profiles/<cluster>/config.yaml` | How Snakemake submits jobs: executor, account, default resources | A new cluster: copy `Roihu/` |

`docs/03-Setup.md` explains each file.

## After an update of the pipeline

A project keeps its own copy of this folder, so an update of the pipeline doesn't change it:

- New settings of `params.yaml` and new images of `.docker.yml` are taken from the pipeline's own files, so a project
  doesn't have to add them. What the project's file says still wins.
- New settings of `config.yaml` and `features.yaml` have defaults in the code.
- `escalation.yaml` is used as it is. A rule without a line gets `small, medium, large`, and the start of a run warns
  about a line whose rule no longer exists. Compare your copy with this one after an update.

The file `CHANGELOG` of the pipeline names what an update changes for a project that is under way.
