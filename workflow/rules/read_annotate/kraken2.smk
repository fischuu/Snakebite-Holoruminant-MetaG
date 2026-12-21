# The libraries are classified in batches (read_annotate: kraken2: batches in params.yaml), one job per batch and
# database. With one batch, the rule is read_annotate__kraken2__assign as before. With more, each batch is a rule of its
# own, read_annotate__kraken2__assign__batch<N>, as each has other result files, and all of them take the line of
# read_annotate__kraken2__assign in escalation.yaml.
_KRAKEN2_BATCH_COUNT = params["read_annotate"]["kraken2"]["batches"]
KRAKEN2_BATCHES = kraken2_batches(SAMPLE_LIBRARY, _KRAKEN2_BATCH_COUNT)
_KRAKEN2_ESCALATION = get_escalation_order("read_annotate__kraken2__assign")
if int(_KRAKEN2_BATCH_COUNT) > 1:
    ESCALATION_CONFIG.pop("read_annotate__kraken2__assign", None)

for _batch, _libraries in KRAKEN2_BATCHES:
    _name = kraken2_rule_name(_batch, _KRAKEN2_BATCH_COUNT)
    _suffix = "" if int(_KRAKEN2_BATCH_COUNT) == 1 else f".batch{_batch}"
    ESCALATION_CONFIG[_name] = _KRAKEN2_ESCALATION

    rule read_annotate__kraken2__assign:
        """Classify the libraries of one batch against one kraken2 database in a single job

        Kraken2 can't keep a database in memory from one call to the next, so the database is copied once to fast
        storage on the node (/dev/shm, else the local disk, and on the last attempt it's read where it is), and every
        library is classified against that copy. The copy is in a folder of the job's own and is removed however the
        job ends, except when it's killed with SIGKILL.

        Kraken2 gets the libraries as fastp left them, with the reads of the hosts still in them, while the other
        tools of this module get the reads without the hosts.
        """
        name:
            _name
        input:
            forwards=[
                FASTP / f"{sample_id}.{library_id}_1.fq.gz"
                for sample_id, library_id in _libraries
            ],
            reverses=[
                FASTP / f"{sample_id}.{library_id}_2.fq.gz"
                for sample_id, library_id in _libraries
            ],
            database=lambda w: features["databases"]["kraken2"][w.kraken_db],
        output:
            out_gzs=[
                KRAKEN2 / "{kraken_db}" / f"{sample_id}.{library_id}.out.gz"
                for sample_id, library_id in _libraries
            ],
            reports=[
                KRAKEN2 / "{kraken_db}" / f"{sample_id}.{library_id}.report"
                for sample_id, library_id in _libraries
            ],
        log:
            KRAKEN2 / f"{{kraken_db}}{_suffix}.log",
        benchmark:
            KRAKEN2 / f"benchmark/{{kraken_db}}{_suffix}.tsv"
        threads: esc("cpus", _name)
        resources:
            runtime=esc("runtime", _name),
            mem_mb=esc("mem_mb", _name),
            cpus_per_task=esc("cpus", _name),
            slurm_partition=esc("partition", _name),
            gres=esc("nvme", _name),
            attempt=esc("attempt", _name),
            # Among the resources and not the params, as a changed param makes Snakemake run a finished job again
            max_attempt=len(_KRAKEN2_ESCALATION),
        params:
            out_folder=lambda w: KRAKEN2 / w.kraken_db,
            extra=params["read_annotate"]["kraken2"]["extra"],
            run_in_shm=switch(config["kraken2_shm"], "kraken2_shm"),
            copy_dbs=switch(config["copy_dbs"], "copy_dbs"),
            shm_dir=FAST_STORAGE,
            nvme_dir=LOCAL_STORAGE,
        container:
            docker["preprocess"]
        # The command keeps the indentation of the rule before 0.9, when it wasn't in a loop. Snakemake counts the
        # spaces as part of the command, and with 4 more it would run Kraken2 again in every project from before.
        shell:
            """
        exec > {log} 2>&1
        echo "[attempt {resources.attempt}] starting kraken2 assign for {wildcards.kraken_db}"
        debug "threads={threads}, out_folder={params.out_folder}, run_in_shm={params.run_in_shm}, copy_dbs={params.copy_dbs} extra={params.extra}"
        mkdir --parents {params.out_folder}

        fast="{params.shm_dir}"
        if [ "{params.run_in_shm}" != "True" ]; then
            echo "kraken2_shm is off, so the database isn't copied to $fast"
            fast=""
        fi

        # stage_database is one of the functions that every command starts with (shell.prefix in the Snakefile). It
        # copies the .k2d files to a folder of this job's own, which is removed however the job ends
        db={input.database}
        if [ "{params.copy_dbs}" = "True" ]; then
            stage_database db {wildcards.kraken_db} {input.database} "$fast" "{params.nvme_dir}" \
                {resources.attempt} {resources.max_attempt} "*.k2d"
        else
            echo "copy_dbs is off, so the database is read where it is"
        fi

        echo "running kraken2 against $db"
        forwards=({input.forwards})
        reverses=({input.reverses})
        for i in "${{!forwards[@]}}"; do
            forward=${{forwards[$i]}}
            reverse=${{reverses[$i]}}
            sample_id=$(basename "$forward" _1.fq.gz)
            out_gz={params.out_folder}/${{sample_id}}.out.gz
            report={params.out_folder}/${{sample_id}}.report
            sample_log={params.out_folder}/${{sample_id}}.log

            echo "classifying $sample_id"
            debug "forward=$forward reverse=$reverse out_gz=$out_gz report=$report"
            kraken2 \
                --db "$db" \
                --threads {threads} \
                --gzip-compressed \
                --paired \
                --report "$report" \
                --memory-mapping \
                {params.extra} \
                "$forward" "$reverse" \
                2> "$sample_log" \
                | pigz --processes {threads} > "$out_gz"
        done
        """


rule read_annotate__kraken2:
    """Aggregate kraken2 reports for every sample against every configured database"""
    input:
        [
            KRAKEN2 / kraken_db / f"{sample_id}.{library_id}.report"
            for sample_id, library_id in SAMPLE_LIBRARY
            for kraken_db in features["databases"]["kraken2"]
        ],
