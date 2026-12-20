rule read_annotate__krona__visualize:
    """Draw the Kraken2 report of one library as a Krona chart"""
    input:
        KRAKEN2 / "{kraken_db}" / "{sample_id}.{library_id}.report",
    output:
        KRONA / "{kraken_db}" / "{sample_id}.{library_id}.html",
    log:
        KRONA / "{kraken_db}_{sample_id}.{library_id}.log",
    benchmark:
        KRONA / "benchmark/{kraken_db}_{sample_id}.{library_id}.tsv"
    threads: esc("cpus", "read_annotate__krona__visualize")
    resources:
        runtime=esc("runtime", "read_annotate__krona__visualize"),
        mem_mb=esc("mem_mb", "read_annotate__krona__visualize"),
        cpus_per_task=esc("cpus", "read_annotate__krona__visualize"),
        slurm_partition=esc("partition", "read_annotate__krona__visualize"),
        gres=lambda wc, attempt: f"{get_resources(wc, attempt, 'read_annotate__krona__visualize')['nvme']}",
        attempt=esc("attempt", "read_annotate__krona__visualize"),
    container:
        docker["krona"]
    params:
        krona_db=features["databases"]["krona"],
    shell:
        """
        exec > {log} 2>&1
        debug "input={input} output={output} krona_db={params.krona_db}"
        # Columns of a Kraken2 report: 5 is the taxon, 3 the reads assigned directly to it.
        # -q 0: a report has no read names. Without it, Krona takes the percentages in column 1 for them, and writes
        # one file per taxon next to the chart when the report has more than 10,000 lines.
        ktImportTaxonomy -q 0 -t 5 -m 3 {input} -o {output} --tax {params.krona_db}
        """


rule read_annotate__krona:
    """Run krona for the kraken output"""
    input:
        [
            KRONA / kraken_db / f"{sample_id}.{library_id}.html"
            for sample_id, library_id in SAMPLE_LIBRARY
            for kraken_db in features["databases"]["kraken2"]
        ],
