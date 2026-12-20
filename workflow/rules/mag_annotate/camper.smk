rule mag_annotate__camper__annotate:
    """Annotate the genes that DRAM found in the MAG catalogue with CAMPER, and summarize them"""
    input:
        genes=DRAM / "annotate" / "genes.faa",
        annotation=DRAM / "annotate" / "annotations.tsv",
    output:
        annotation=CAMPER / "annotations.tsv",
        distill=CAMPER / "distill.tsv",
    log:
        CAMPER / "camper.log",
    benchmark:
        CAMPER / "benchmark.tsv"
    container:
        docker["camper"]
    params:
        camper_dir=CAMPER,
        camper_db=features["databases"]["camper"],
        local_storage=LOCAL_STORAGE,
    threads: esc("cpus", "mag_annotate__camper__annotate")
    resources:
        runtime=esc("runtime", "mag_annotate__camper__annotate"),
        mem_mb=esc("mem_mb", "mag_annotate__camper__annotate"),
        cpus_per_task=esc("cpus", "mag_annotate__camper__annotate"),
        slurm_partition=esc("partition", "mag_annotate__camper__annotate"),
        gres=lambda wc, attempt: f"{get_resources(wc, attempt, 'mag_annotate__camper__annotate')['nvme']}",
        attempt=esc("attempt", "mag_annotate__camper__annotate"),
    shell:
        """
        exec > {log} 2>&1
        debug "threads={threads} camper_dir={params.camper_dir} camper_db={params.camper_db} local_storage={params.local_storage}"

        # A copy of the database of this job's own, on the local disk if the cluster has one. This and the two folders
        # below are removed however the job ends (job_tmp is a function of shell.prefix in the Snakefile).
        db_parent={params.camper_dir}
        if [ -n "{params.local_storage}" ]; then
            db_parent="{params.local_storage}"
        fi
        mkdir -p "$db_parent"
        job_tmp tmp_db_dir "$db_parent/camper_db.XXXXXX"
        cp {params.camper_db}/* "$tmp_db_dir"

        # camper_annotate wants to create its output folder itself
        job_tmp work {params.camper_dir}/work.XXXXXX
        tmpdir="$work/annotate"

        # camper_annotate starts HMMER and DIAMOND, which look up $TMPDIR themselves. On a cluster that can be a folder
        # of the SLURM job that the container doesn't see, so they get a folder of this job's own.
        job_tmp sys_tmp_dir /tmp/camper.XXXXXX
        export TMPDIR="$sys_tmp_dir"

        camper_annotate -i {input.genes} \
                        -o "$tmpdir" \
                        --threads {threads} \
                        --camper_fa_db_loc "$tmp_db_dir/CAMPER_blast.faa" \
                        --camper_fa_db_cutoffs_loc "$tmp_db_dir/CAMPER_blast_scores.tsv" \
                        --camper_hmm_loc "$tmp_db_dir/CAMPER.hmm" \
                        --camper_hmm_cutoffs_loc "$tmp_db_dir/CAMPER_hmm_scores.tsv"

        camper_distill -a "$tmpdir/annotations.tsv" \
                       -o {output.distill} \
                       --camper_distillate "$tmp_db_dir/CAMPER_distillate.tsv"

        mv "$tmpdir"/* {params.camper_dir}/
        """


rule mag_annotate__camper:
    """Run CAMPER on the MAG catalogue"""
    input:
        rules.mag_annotate__camper__annotate.output,
