rule mag_annotate__quast__run:
    """Assembly statistics of the MAG catalogue with QUAST"""
    input:
        MAG_CATALOGUE,
    output:
        directory(QUAST),
    log:
        QUAST / "quast.log",
    benchmark:
        QUAST / "benchmark.tsv"
    container:
        docker["mag_annotate"]
    threads: esc("cpus", "mag_annotate__quast__run")
    resources:
        runtime=esc("runtime", "mag_annotate__quast__run"),
        mem_mb=esc("mem_mb", "mag_annotate__quast__run"),
        cpus_per_task=esc("cpus", "mag_annotate__quast__run"),
        slurm_partition=esc("partition", "mag_annotate__quast__run"),
        gres=lambda wc, attempt: f"{get_resources(wc, attempt, 'mag_annotate__quast__run')['nvme']}",
        attempt=esc("attempt", "mag_annotate__quast__run"),
    shell:
        """
        exec > {log} 2>&1
        debug "threads={threads} catalogue={input} output={output}"
        quast -o {output} -t {threads} {input}
        """


rule mag_annotate__quast:
    """Assembly statistics of the MAG catalogue with QUAST"""
    input:
        rules.mag_annotate__quast__run.output,
