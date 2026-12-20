#!/usr/bin/env bash
# Stop at the first command that fails, also in a pipe, and not after a wrong path has been passed on
set -eo pipefail

# Set the project relevant paths
################################################################################
projectFolder="/scratch/project_XXXXXXX/my_project"
configFile="${projectFolder}/config/config.yaml"

# Setup the server profile. You can copy the default profile and adjust it to your hpc.
# Check that the generic command meets the requirements from your (slurm) executor.
# It is recommended to copy the Profile folder to a new folder with the name of
# your cluster
################################################################################
Profile=$projectFolder/config/profiles/Roihu

# Debug verbosity for the pipeline's own [DEBUG] messages (Snakefile-parse-time
# and per-rule shell scripts). Off by default; turn on per-run without editing
# this file, e.g.:
#   PIPELINE_DEBUG=1 bash run_Snakebite-Holoruminant-MetaG.sh read_annotate__kraken2
# Relies on sbatch/Apptainer inheriting the submitting shell's environment
# (the default here, since neither the SLURM profile nor --singularity-args
# below set --export=NONE / --cleanenv).
################################################################################
export PIPELINE_DEBUG="${PIPELINE_DEBUG:-0}"

# Make Snakemake available. Here is an example, how it would be loaded with the
# module system, but other systems might have it available per standard installation.
# In that case you can comment out the follwing line
################################################################################
# On CSC's Roihu. Don't use snakemake/9.14.0 there: versions 9.14.0 to 9.14.4 stop every SLURM job with
# "assert self.workflow.is_main_process" (Snakemake issue 3853, fixed in 9.14.5).
module load snakemake/9.27.1

# For use with Apptainer, set these variables
################################################################################
export APPTAINER_TMPDIR="/scratch/project_XXXXXXX/tmp"
export APPTAINER_CACHEDIR="/scratch/project_XXXXXXX/tmp"
mkdir -p "$APPTAINER_TMPDIR"
mkdir -p "$APPTAINER_CACHEDIR"

# Snakemake cache
# Per default, snakemake writes caches to <home>/.cache/snakemake/... which can
# be rather limited on HPC and could lead to unexpected out-of-discspace errors.
# You can set this variable to adjust the path for the cache
################################################################################
# export XDG_CACHE_HOME="<filepath>"

# Create the rulegraph
################################################################################
#snakemake -s $pipelineFolder/workflow/Snakefile \
#          --configfile $projectFolder/config/config.yaml \
#          --rulegraph | dot -T png > $projectFolder/workflow.png


# Helper: read YAML value (simple key: value, no nesting). A comment after the value is left out, and a key that
# the file doesn't have gives nothing, which is reported below
################################################################################
read_yaml() {
    local key="$1"
    local file="$2"
    { grep -m 1 -E "^[[:space:]]*${key}:" "$file" || true; } \
        | sed -E -e "s/^[^:]+:[[:space:]]*//" -e "s/[[:space:]]+#.*$//" -e "s/[[:space:]]+$//" \
        | tr -d '"'
}

# Helper: Extract pipeline_folder from pipeline config
################################################################################
pipelineFolder="$(read_yaml pipeline_folder "$configFile")"
metaspades_slots="$(read_yaml metaspades_slots "$configFile")"

if [[ -z "$pipelineFolder" ]]; then
    echo "ERROR: pipeline_folder not defined in $configFile" >&2
    exit 1
fi

if [[ -z "$metaspades_slots" ]]; then
    echo "ERROR: metaspades_slots not defined in $configFile" >&2
    exit 1
fi

echo "config file      : ${configFile}"
echo "Project folder   : ${projectFolder}"
echo "Debug level      : ${PIPELINE_DEBUG}"


# Run the pipeline (singularity/apptainer)
# Important adjustments: 
# --jobs, how many parallel jobs do you allow on your system for this project. It wins over "jobs:" in the profile
# --singularity-args, are the important folders and paths bound to the containers? If you are unsure, go with the defaults and check for errors.
#   /scratch, /projappl and /users are the disks of CSC's clusters: on another system, name the ones that hold the
#   project, the pipeline and the databases
################################################################################
mkdir -p "$projectFolder/tmp"

snakemake -s "$pipelineFolder/workflow/Snakefile" \
          --jobs 150 \
          --use-singularity \
          --configfile "$projectFolder/config/config.yaml" \
          --profile "$Profile" \
          --singularity-args "-B /scratch,/projappl,/users,/dev/shm:/dev/shm,/run,$projectFolder/tmp:/tmp" \
          --singularity-prefix "$projectFolder/docker_images/" \
          --latency-wait 60 \
          --scheduler greedy \
          --resources metaspades_slots="$metaspades_slots" \
          --restart-times 0 \
          --retries 0  \
          "$@"
