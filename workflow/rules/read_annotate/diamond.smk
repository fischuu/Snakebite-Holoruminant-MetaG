rule read_annotate__diamond__assign:
    """Compare the reads of one library with a protein database (DIAMOND blastx), forward and reverse reads apart

    The database is copied to fast storage on the node if there is room (/dev/shm, else the local disk). Without
    room, the job stops and comes back with the next resource set, and only the last attempt reads the database
    where it is.
    """
    input:
        forwards=CLEAN_FORWARD,
        reverses=CLEAN_REVERSE,
        database=lambda w: features["databases"]["diamond"][w.diamond_db],
    output:
        out_R1=DIAMOND / "{diamond_db}" / "{sample_id}.{library_id}_R1.out",
        out_R2=DIAMOND / "{diamond_db}" / "{sample_id}.{library_id}_R2.out",
    log:
        DIAMOND / "{diamond_db}_{sample_id}_{library_id}.log",
    benchmark:
        DIAMOND / "benchmark/{diamond_db}_{sample_id}_{library_id}.tsv"
    threads: esc("cpus", "read_annotate__diamond__assign")
    resources:
        runtime=esc("runtime", "read_annotate__diamond__assign"),
        mem_mb=esc("mem_mb", "read_annotate__diamond__assign"),
        cpus_per_task=esc("cpus", "read_annotate__diamond__assign"),
        slurm_partition=esc("partition", "read_annotate__diamond__assign"),
        gres=lambda wc, attempt: f"{get_resources(wc, attempt, 'read_annotate__diamond__assign')['nvme']}",
        attempt=esc("attempt", "read_annotate__diamond__assign"),
        # Among the resources and not the params, as a changed param makes Snakemake run a finished job again
        max_attempt=len(get_escalation_order("read_annotate__diamond__assign")),
    params:
        max_target_seqs=params["read_annotate"]["diamond"]["max-target-seqs"],
        run_in_shm=switch(config["diamond_shm"], "diamond_shm"),
        copy_dbs=switch(config["copy_dbs"], "copy_dbs"),
        fast_storage=FAST_STORAGE,
        local_storage=LOCAL_STORAGE,
    container:
        docker["mag_annotate"]
    shell:
        """
        try_log={log}.try{resources.attempt}
        exec > "$try_log" 2>&1
        debug "threads={threads} run_in_shm={params.run_in_shm} copy_dbs={params.copy_dbs} forwards={input.forwards} out_R1={output.out_R1} out_R2={output.out_R2}"

        fast="{params.fast_storage}"
        if [ "{params.run_in_shm}" != "True" ]; then
            echo "diamond_shm is off, so the database isn't copied to $fast"
            fast=""
        fi

        # stage_database is one of the functions that every command starts with (shell.prefix in the Snakefile). The copy
        # is in a folder of this job's own, as the jobs of other libraries on the same node copy the same database at the
        # same time. It is removed however the job ends
        db={input.database}
        if [ "{params.copy_dbs}" = "True" ]; then
            stage_database db {wildcards.diamond_db} {input.database} "$fast" "{params.local_storage}" \
                {resources.attempt} {resources.max_attempt}
        else
            echo "copy_dbs is off, so the database is read where it is"
        fi

        echo "Running DIAMOND with the database $db"
        diamond blastx -d "$db" -q {input.forwards} -o {output.out_R1} -p {threads} --max-target-seqs {params.max_target_seqs}
        diamond blastx -d "$db" -q {input.reverses} -o {output.out_R2} -p {threads} --max-target-seqs {params.max_target_seqs}
        mv "$try_log" {log}
        """


rule read_annotate__diamond__summarise:
    """One table of all libraries from the hits against one database: summary_a.tsv and summary_b.tsv

    workflow/scripts/R/diamond_summary.R says what the two tables count. How it reads the names of the hits is a
    setting for each database, `read_annotate: diamond: names` in params.yaml.
    """
    input:
        hits=lambda w: [
            DIAMOND / w.diamond_db / f"{sample_id}.{library_id}_{end}.out"
            for end in ("R1", "R2")
            for sample_id, library_id in SAMPLE_LIBRARY
        ],
    output:
        a=DIAMOND / "{diamond_db}" / "summary_a.tsv",
        b=DIAMOND / "{diamond_db}" / "summary_b.tsv",
    log:
        DIAMOND / "{diamond_db}" / "read_annotate__diamond__summarise.log",
    benchmark:
        DIAMOND / "benchmark/{diamond_db}.summarise.tsv"
    threads: esc("cpus", "read_annotate__diamond__summarise")
    resources:
        runtime=esc("runtime", "read_annotate__diamond__summarise"),
        mem_mb=esc("mem_mb", "read_annotate__diamond__summarise"),
        cpus_per_task=esc("cpus", "read_annotate__diamond__summarise"),
        slurm_partition=esc("partition", "read_annotate__diamond__summarise"),
        gres=lambda wc, attempt: f"{get_resources(wc, attempt, 'read_annotate__diamond__summarise')['nvme']}",
        attempt=esc("attempt", "read_annotate__diamond__summarise"),
    params:
        script_folder=SCRIPT_FOLDER,
        names=lambda w: diamond_names("read_annotate", w.diamond_db),
        # With "max-target-seqs: 0" DIAMOND reports all hits of a read, and all of them count. Else only the best one
        best_hit_only=str(bool(params["read_annotate"]["diamond"]["max-target-seqs"])).upper(),
    container:
        docker["r_report"]
    shell:
        """
        exec > {log} 2>&1
        debug "database={wildcards.diamond_db} names={params.names} best_hit_only={params.best_hit_only}"
        Rscript --vanilla {params.script_folder}/R/diamond_summary.R {params.names} {params.best_hit_only} \
            {output.a} {output.b} {input.hits}
        """

rule read_annotate__diamond:
    """The hits of every library against every DIAMOND database, and their summary tables"""
    input:
        [
            DIAMOND / diamond_db / f"{sample_id}.{library_id}_R1.out"
            for sample_id, library_id in SAMPLE_LIBRARY
            for diamond_db in features["databases"]["diamond"]
        ]
        + [
            DIAMOND / diamond_db / f"{sample_id}.{library_id}_R2.out"
            for sample_id, library_id in SAMPLE_LIBRARY
            for diamond_db in features["databases"]["diamond"]
        ]
        + [
            DIAMOND / diamond_db / "summary_a.tsv"
            for diamond_db in features["databases"]["diamond"]
        ]
        + [
            DIAMOND / diamond_db / "summary_b.tsv"
            for diamond_db in features["databases"]["diamond"]
        ],
