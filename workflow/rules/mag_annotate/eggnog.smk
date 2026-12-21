rule mag_annotate__eggnog__run:
    """Annotate the MAG catalogue with eggNOG-mapper, which also finds the genes (Prodigal, in its metagenome mode)"""
    input:
        contigs=MAG_CATALOGUE,
    output:
        directory(EGGNOG),
    log:
        protected(EGGNOG / "eggnog.log"),
    benchmark:
        EGGNOG / "benchmark.tsv"
    container:
        docker["eggnog"]
    params:
        out_dir=EGGNOG,
        db=features["databases"]["eggnog"],
        prefix="eggnog",
        tmp_storage=config["tmp_storage"],
        copy_dbs=switch(config["copy_dbs"], "copy_dbs"),
    threads: esc("cpus", "mag_annotate__eggnog__run")
    resources:
        runtime=esc("runtime", "mag_annotate__eggnog__run"),
        mem_mb=esc("mem_mb", "mag_annotate__eggnog__run"),
        cpus_per_task=esc("cpus", "mag_annotate__eggnog__run"),
        slurm_partition=esc("partition", "mag_annotate__eggnog__run"),
        gres=lambda wc, attempt: f"{get_resources(wc, attempt, 'mag_annotate__eggnog__run')['nvme']}",
        attempt=esc("attempt", "mag_annotate__eggnog__run"),
    shell:
        """
        exec 2>> {log}
        debug "db={params.db} tmp_storage={params.tmp_storage} out_dir={params.out_dir} threads={threads} contigs={input.contigs}"

        # The database is larger than the local disk of many jobs, so it's only copied if it fits. The copy is in a
        # folder of this job's own, which is removed however the job ends (job_tmp is a function of shell.prefix in
        # the Snakefile).
        data_dir={params.db}
        if [ "{params.copy_dbs}" = "True" ]; then
            mkdir --parents "{params.tmp_storage}"
            db_size=$(du -sbL {params.db} | cut -f1)
            tmp_avail=$(df --output=avail -B1 "{params.tmp_storage}" | tail -n 1)
            if [ "$db_size" -lt "$tmp_avail" ]; then
                job_tmp data_dir "{params.tmp_storage}/mag_annotate__eggnog__run.XXXXXX"
                cp -r {params.db}/* "$data_dir"
                debug "eggnog db copied to $data_dir ($(du -sh "$data_dir" 2>/dev/null | cut -f1))"
            else
                echo "The database doesn't fit into {params.tmp_storage}, so it stays where it is" >&2
            fi
        fi

        emapper.py -m diamond \
                   --data_dir "$data_dir" \
                   --itype metagenome \
                   --genepred prodigal \
                   --dbmem \
                   --no_file_comments \
                   --cpu {threads} \
                   -i {input.contigs} \
                   --output_dir {params.out_dir} \
                   -o {params.prefix}
        """


rule mag_annotate__eggnog:
    """Annotate the MAG catalogue with eggNOG-mapper"""
    input:
        rules.mag_annotate__eggnog__run.output,
