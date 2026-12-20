rule contig_annotate__diamond__assign:
    """Compare the predicted proteins of one assembly with a protein database (DIAMOND blastp)

    The database is copied to fast storage on the node if there is room (/dev/shm, else the local disk). Without
    room, the job stops and comes back with the next resource set, and only the last attempt reads the database
    where it is.
    """
    input:
        fa=CONTIG_PRODIGAL / "{assembly_id}/{assembly_id}.prodigal.fa",
        database=lambda w: features["databases"]["diamond_contig_protein"][w.diamond_db],
    output:
        CONTIG_DIAMOND / "{diamond_db}" / "{assembly_id}.out",
    log:
        CONTIG_DIAMOND / "{diamond_db}_{assembly_id}.log",
    benchmark:
        CONTIG_DIAMOND / "benchmark/{diamond_db}_{assembly_id}.tsv"
    threads: esc("cpus", "contig_annotate__diamond__assign")
    resources:
        runtime=esc("runtime", "contig_annotate__diamond__assign"),
        mem_mb=esc("mem_mb", "contig_annotate__diamond__assign"),
        cpus_per_task=esc("cpus", "contig_annotate__diamond__assign"),
        slurm_partition=esc("partition", "contig_annotate__diamond__assign"),
        gres=lambda wc, attempt: f"{get_resources(wc, attempt, 'contig_annotate__diamond__assign')['nvme']}",
        attempt=esc("attempt", "contig_annotate__diamond__assign"),
        # Among the resources and not the params, as a changed param makes Snakemake run a finished job again
        max_attempt=len(get_escalation_order("contig_annotate__diamond__assign")),
    params:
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
        debug "threads={threads} run_in_shm={params.run_in_shm} copy_dbs={params.copy_dbs} fa={input.fa} output={output}"

        fast="{params.fast_storage}"
        if [ "{params.run_in_shm}" != "True" ]; then
            echo "diamond_shm is off, so the database isn't copied to $fast"
            fast=""
        fi

        # stage_database is one of the functions that every command starts with (shell.prefix in the Snakefile). The copy
        # is in a folder of this job's own, as the jobs of other assemblies on the same node copy the same database at
        # the same time. It is removed however the job ends
        db={input.database}
        if [ "{params.copy_dbs}" = "True" ]; then
            stage_database db {wildcards.diamond_db} {input.database} "$fast" "{params.local_storage}" \
                {resources.attempt} {resources.max_attempt}
        else
            echo "copy_dbs is off, so the database is read where it is"
        fi

        echo "Running DIAMOND with the database $db"
        diamond blastp -d "$db" -q {input.fa} -o {output} -p {threads}
        mv "$try_log" {log}
        """


rule contig_annotate__diamond__summarise:
    """One table of all assemblies from the hits against one database: summary_a.tsv and summary_b.tsv

    workflow/scripts/R/diamond_summary.R says what the two tables count. How it reads the names of the hits is a
    setting for each database, `contig_annotate: diamond: names` in params.yaml.
    """
    input:
        hits=lambda w: [
            CONTIG_DIAMOND / w.diamond_db / f"{assembly_id}.out"
            for assembly_id in ASSEMBLIES
        ],
    output:
        a=CONTIG_DIAMOND / "{diamond_db}" / "summary_a.tsv",
        b=CONTIG_DIAMOND / "{diamond_db}" / "summary_b.tsv",
    log:
        CONTIG_DIAMOND / "{diamond_db}" / "contig_annotate__diamond__summarise.log",
    benchmark:
        CONTIG_DIAMOND / "benchmark/{diamond_db}.summarise.tsv"
    threads: esc("cpus", "contig_annotate__diamond__summarise")
    resources:
        runtime=esc("runtime", "contig_annotate__diamond__summarise"),
        mem_mb=esc("mem_mb", "contig_annotate__diamond__summarise"),
        cpus_per_task=esc("cpus", "contig_annotate__diamond__summarise"),
        slurm_partition=esc("partition", "contig_annotate__diamond__summarise"),
        gres=lambda wc, attempt: f"{get_resources(wc, attempt, 'contig_annotate__diamond__summarise')['nvme']}",
        attempt=esc("attempt", "contig_annotate__diamond__summarise"),
    params:
        script_folder=SCRIPT_FOLDER,
        names=lambda w: diamond_names("contig_annotate", w.diamond_db),
        # A protein counts for its best hit
        best_hit_only="TRUE",
    container:
        docker["r_report"]
    shell:
        """
        exec > {log} 2>&1
        debug "database={wildcards.diamond_db} names={params.names} best_hit_only={params.best_hit_only}"
        Rscript --vanilla {params.script_folder}/R/diamond_summary.R {params.names} {params.best_hit_only} \
            {output.a} {output.b} {input.hits}
        """

rule contig_annotate__diamond:
    """The hits of every assembly's proteins against every DIAMOND database for proteins, and their summary tables"""
    input:
        [
            CONTIG_DIAMOND / diamond_db / f"{assembly_id}.out"
            for assembly_id in ASSEMBLIES
            for diamond_db in features["databases"]["diamond_contig_protein"]
        ]
        + [
            CONTIG_DIAMOND / diamond_db / f"summary_{table}.tsv"
            for diamond_db in features["databases"]["diamond_contig_protein"]
            for table in ("a", "b")
        ],
