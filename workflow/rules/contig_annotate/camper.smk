rule contig_annotate__camper__annotate:
    """Annotate the proteins of one assembly with CAMPER, and summarize them"""
    input:
        fa=CONTIG_PRODIGAL / "{assembly_id}/{assembly_id}.prodigal.fa",
    output:
        annotation=CONTIG_CAMPER / "{assembly_id}" / "annotations.tsv",
        distillate=CONTIG_CAMPER / "{assembly_id}" / "distillate.tsv",
    log:
        CONTIG_CAMPER / "{assembly_id}.log",
    benchmark:
        CONTIG_CAMPER / "benchmark/{assembly_id}.tsv"
    container:
        docker["camper"]
    params:
        camper_dir=CONTIG_CAMPER,
        out_dir=lambda wildcards: f"{CONTIG_CAMPER}/{wildcards.assembly_id}",
        camper_db=features["databases"]["camper"],
        local_storage=LOCAL_STORAGE,
    threads: esc("cpus", "contig_annotate__camper__annotate")
    resources:
        runtime=esc("runtime", "contig_annotate__camper__annotate"),
        mem_mb=esc("mem_mb", "contig_annotate__camper__annotate"),
        cpus_per_task=esc("cpus", "contig_annotate__camper__annotate"),
        slurm_partition=esc("partition", "contig_annotate__camper__annotate"),
        gres=lambda wc, attempt: f"{get_resources(wc, attempt, 'contig_annotate__camper__annotate')['nvme']}",
        attempt=esc("attempt", "contig_annotate__camper__annotate"),
    shell:
        """
        exec > {log} 2>&1
        debug "assembly_id={wildcards.assembly_id} threads={threads} camper_db={params.camper_db} local_storage={params.local_storage}"

        # A copy of the database of this job's own, on the local disk if the cluster has one. Before, the jobs of all
        # assemblies on a node copied to folders that were never removed. job_tmp is a function of shell.prefix in the
        # Snakefile: its folders are removed however the job ends.
        mkdir -p {params.out_dir}
        db_parent={params.out_dir}
        if [ -n "{params.local_storage}" ]; then
            db_parent="{params.local_storage}"
        fi
        mkdir -p "$db_parent"
        job_tmp tmp_db_dir "$db_parent/camper_db.{wildcards.assembly_id}.XXXXXX"
        cp {params.camper_db}/CAMPER.hmm {params.camper_db}/CAMPER_hmm_scores.tsv {params.camper_db}/CAMPER_blast.faa \
            {params.camper_db}/CAMPER_blast_scores.tsv {params.camper_db}/CAMPER_distillate.tsv "$tmp_db_dir"/

        # camper_annotate wants to create its output folder itself
        job_tmp work {params.out_dir}/work.XXXXXX
        tmpdir="$work/annotate"

        camper_annotate -i {input} \
                        -o "$tmpdir" \
                        --threads {threads} \
                        --camper_fa_db_loc "$tmp_db_dir/CAMPER_blast.faa" \
                        --camper_fa_db_cutoffs_loc "$tmp_db_dir/CAMPER_blast_scores.tsv" \
                        --camper_hmm_loc "$tmp_db_dir/CAMPER.hmm" \
                        --camper_hmm_cutoffs_loc "$tmp_db_dir/CAMPER_hmm_scores.tsv"

        camper_distill -a "$tmpdir/annotations.tsv" \
                       -o {output.distillate} \
                       --camper_distillate "$tmp_db_dir/CAMPER_distillate.tsv"

        mv "$tmpdir"/* {params.out_dir}/
        """


rule contig_annotate__camper:
    """Run CAMPER on the proteins of every assembly"""
    input:
        [
            CONTIG_CAMPER / f"{assembly_id}" / "annotations.tsv"
            for assembly_id in ASSEMBLIES
        ],
