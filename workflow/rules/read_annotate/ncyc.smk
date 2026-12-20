rule read_annotate__ncyc__prepare_input:
    """Count the reads of every file, as NCycProfiler wants a table with the number of reads of each"""
    input:
        forwards=[
            CLEAN_READS / f"{sample_id}.{library_id}_1.fq.gz"
            for sample_id, library_id in SAMPLE_LIBRARY
        ],
        reverses=[
            CLEAN_READS / f"{sample_id}.{library_id}_2.fq.gz"
            for sample_id, library_id in SAMPLE_LIBRARY
        ],
    output:
        NCYC / "ncyc_samples.tsv",
    log:
        NCYC / "log" / "ncyc_samples.log",
    benchmark:
        NCYC / "benchmark" / "ncyc_samples.tsv"
    container:
        docker["mag_annotate"]
    threads: esc("cpus", "read_annotate__ncyc__prepare_input")
    resources:
        runtime=esc("runtime", "read_annotate__ncyc__prepare_input"),
        mem_mb=esc("mem_mb", "read_annotate__ncyc__prepare_input"),
        cpus_per_task=esc("cpus", "read_annotate__ncyc__prepare_input"),
        slurm_partition=esc("partition", "read_annotate__ncyc__prepare_input"),
        gres=lambda wc, attempt: f"{get_resources(wc, attempt, 'read_annotate__ncyc__prepare_input')['nvme']}",
        attempt=esc("attempt", "read_annotate__ncyc__prepare_input"),
    params:
        script_folder=SCRIPT_FOLDER,
    shell:
        """
        exec > {log} 2>&1
        debug "files=$(echo {input.forwards} {input.reverses} | wc -w) output={output}"
        bash {params.script_folder}/prepare_ncyc_inputs.sh {output} fq.gz {input.forwards} {input.reverses}
        """


rule read_annotate__ncyc__run:
    """Genes of the nitrogen cycle in the reads of all libraries (NCycProfiler with DIAMOND)

    NCycProfiler takes every file of a folder and writes DIAMOND's hits next to the reads first. So it gets a folder of
    this job's own with links to the listed reads, and not the folder of the clean reads with all it holds.
    """
    input:
        samples=NCYC / "ncyc_samples.tsv",
        forwards=[
            CLEAN_READS / f"{sample_id}.{library_id}_1.fq.gz"
            for sample_id, library_id in SAMPLE_LIBRARY
        ],
        reverses=[
            CLEAN_READS / f"{sample_id}.{library_id}_2.fq.gz"
            for sample_id, library_id in SAMPLE_LIBRARY
        ],
    output:
        NCYC / "ncyc_results.tsv",
    log:
        NCYC / "log" / "ncyc_run.log",
    benchmark:
        NCYC / "benchmark" / "ncyc_run.tsv"
    container:
        docker["mag_annotate"]
    threads: esc("cpus", "read_annotate__ncyc__run")
    resources:
        runtime=esc("runtime", "read_annotate__ncyc__run"),
        mem_mb=esc("mem_mb", "read_annotate__ncyc__run"),
        cpus_per_task=esc("cpus", "read_annotate__ncyc__run"),
        slurm_partition=esc("partition", "read_annotate__ncyc__run"),
        gres=lambda wc, attempt: f"{get_resources(wc, attempt, 'read_annotate__ncyc__run')['nvme']}",
        attempt=esc("attempt", "read_annotate__ncyc__run"),
    params:
        script_folder=SCRIPT_FOLDER,
        outdir=NCYC,
        faa=features["databases"]["ncyc"],
    shell:
        """
        exec > {log} 2>&1

        # The other files of the database are expected next to the .faa
        db_folder=$(dirname {params.faa})
        debug "threads={threads} db_faa={params.faa} db_folder=$db_folder outdir={params.outdir}"

        # job_tmp is one of the functions that every command starts with (shell.prefix in the Snakefile): a folder of
        # this job's own, removed however the job ends
        job_tmp links {params.outdir}/reads.XXXXXX
        for reads in {input.forwards} {input.reverses}; do
            ln -s "$(realpath "$reads")" "$links/"
        done

        perl {params.script_folder}/NCycProfiler.PL \
                            -d "$links" \
                            -db_faa {params.faa} \
                            -db_folder "$db_folder" \
                            -m diamond -f fq.gz -s nucl \
                            -si {input.samples} \
                            -of {params.outdir} \
                            -o {output}
        """


rule read_annotate__ncyc:
    """The table of the nitrogen cycle genes of all libraries"""
    input:
        rules.read_annotate__ncyc__run.output,
