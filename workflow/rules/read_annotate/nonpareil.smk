rule read_annotate__nonpareil__run:
    """Estimate sequence coverage/diversity for one sample with Nonpareil

    Nonpareil only takes one read of the pair, and needs a real (decompressed)
    FASTQ file on disk -- it doesn't accept a process-substitution pipe.

    It stops if the query reads (X) are more than 10% of all reads, so a
    library with fewer than 10 * X reads gets as many query reads as it
    allows. A library with fewer than 1000 reads is too small for any
    estimate and is skipped: the `touch()` wrappers below then leave empty
    output files, which the summary and the report take as "no estimate".
    """
    input:
        forward_=CLEAN_FORWARD,
    output:
        touch(NONPAREIL / f"{LIBRARY}.npa"),
        touch(NONPAREIL / f"{LIBRARY}.npc"),
        touch(NONPAREIL / f"{LIBRARY}.npl"),
        touch(NONPAREIL / f"{LIBRARY}.npo"),
    log:
        NONPAREIL / f"{LIBRARY}.log",
    benchmark:
        NONPAREIL / f"benchmark/{LIBRARY}.tsv"
    container:
        docker["preprocess"]
    params:
        X=params["read_annotate"]["nonpareil"]["X"],
        tmp=config["tmp_storage"],
    threads: esc("cpus", "read_annotate__nonpareil__run")
    resources:
        runtime=esc("runtime", "read_annotate__nonpareil__run"),
        mem_mb=esc("mem_mb", "read_annotate__nonpareil__run"),
        cpus_per_task=esc("cpus", "read_annotate__nonpareil__run"),
        slurm_partition=esc("partition", "read_annotate__nonpareil__run"),
        gres=lambda wc, attempt: f"{get_resources(wc, attempt, 'read_annotate__nonpareil__run')['nvme']}",
        attempt=esc("attempt", "read_annotate__nonpareil__run"),
    shell:
        """
        exec > {log} 2>&1
        export TMPDIR={params.tmp}
        prefix={NONPAREIL}/{wildcards.sample_id}.{wildcards.library_id}
        debug "threads={threads} X={params.X} prefix=$prefix"

        # The unpacked reads are in a folder of this job's own, which is removed however the job ends (job_tmp is a
        # function of shell.prefix in the Snakefile). Unpack and count in one go, so that a big file is read only once
        job_tmp work "$prefix.unpacked.XXXXXX"
        lines=$(zcat {input.forward_} | tee "$work/reads_1.fq" | wc -l)
        reads=$((lines / 4))
        queries={params.X}

        if [ "$reads" -lt 1000 ]; then
            echo "WARNING: only $reads clean reads, too few for an estimate. Nonpareil is skipped, and its output is empty."
        else
            if [ "$queries" -gt $((reads / 10)) ]; then
                queries=$((reads / 10))
                echo "WARNING: only $reads clean reads. Nonpareil takes at most 10% as query reads, so X is $queries instead of {params.X}."
            fi
            nonpareil -s "$work/reads_1.fq" -T kmer -b "$prefix" -f fastq -t {threads} -X "$queries"
        fi
        """


rule read_annotate__nonpareil__aggregate:
    """One table with the summary of the Nonpareil curve of every library that has one"""
    input:
        [
            NONPAREIL / f"{sample_id}.{library_id}.npo"
            for sample_id, library_id in SAMPLE_LIBRARY
        ],
    output:
        NONPAREIL / "nonpareil.tsv",
    log:
        NONPAREIL / "nonpareil.log",
    benchmark:
        NONPAREIL / "benchmark/nonpareil.tsv"
    container:
        docker["preprocess"]
    threads: esc("cpus", "read_annotate__nonpareil__aggregate")
    resources:
        runtime=esc("runtime", "read_annotate__nonpareil__aggregate"),
        mem_mb=esc("mem_mb", "read_annotate__nonpareil__aggregate"),
        cpus_per_task=esc("cpus", "read_annotate__nonpareil__aggregate"),
        slurm_partition=esc("partition", "read_annotate__nonpareil__aggregate"),
        gres=lambda wc, attempt: f"{get_resources(wc, attempt, 'read_annotate__nonpareil__aggregate')['nvme']}",
        attempt=esc("attempt", "read_annotate__nonpareil__aggregate"),
    params:
        script_folder=SCRIPT_FOLDER,
    shell:
        """
        exec > {log} 2>&1
        debug "curves=$(echo {input} | wc -w) output={output}"
        Rscript --no-init-file {params.script_folder}/nonpareil_summary.R {output} {input}
        """


rule read_annotate__nonpareil:
    """The Nonpareil curve of every library, and the table of their summaries"""
    input:
        rules.read_annotate__nonpareil__aggregate.output,
