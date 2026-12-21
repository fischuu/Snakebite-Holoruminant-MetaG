rule read_annotate__sylph__profile:
    """The genomes of the database that are in one library, and their abundance, with sylph"""
    input:
        forwards=CLEAN_FORWARD,
        reverses=CLEAN_REVERSE,
        db=features["databases"]["sylph"],
    output:
        PRE_SYLPH / "{sample_id}.{library_id}.profiling.tsv",
    log:
        PRE_SYLPH / "{sample_id}.{library_id}.profiling_report.log",
    benchmark:
        PRE_SYLPH / "benchmark/{sample_id}.{library_id}.tsv"
    container:
        docker["sylph"]
    threads: esc("cpus", "read_annotate__sylph__profile")
    resources:
        runtime=esc("runtime", "read_annotate__sylph__profile"),
        mem_mb=esc("mem_mb", "read_annotate__sylph__profile"),
        cpus_per_task=esc("cpus", "read_annotate__sylph__profile"),
        slurm_partition=esc("partition", "read_annotate__sylph__profile"),
        gres=lambda wc, attempt: f"{get_resources(wc, attempt, 'read_annotate__sylph__profile')['nvme']}",
        attempt=esc("attempt", "read_annotate__sylph__profile"),
    shell:
        """
        exec 2> {log}
        debug "threads={threads} forwards={input.forwards} reverses={input.reverses} db={input.db}"
        sylph profile {input.db} -1 {input.forwards} -2 {input.reverses} -t {threads} > {output}
        """


rule read_annotate__sylph:
    """The sylph profile of every library"""
    input:
        [
            PRE_SYLPH / f"{sample_id}.{library_id}.profiling.tsv"
            for sample_id, library_id in SAMPLE_LIBRARY
        ],
