rule quantify__coverm__genome__run:
    """CoverM values of the MAGs in one library: one table with a column per method

    CoverM gives all methods in one reading of the alignment, in the order they are written. Before, every method
    was a job of its own that read the alignment again.
    """
    input:
        alignment=MAG_CRAM,
        index=MAG_CRAI,
        catalogue=MAG_CATALOGUE,
        fai=MAG_CATALOGUE_FAI,
    output:
        COVERM / "genome" / f"{LIBRARY}.tsv",
    container:
        docker["quantify"]
    threads: esc("cpus", "quantify__coverm__genome__run")
    resources:
        runtime=esc("runtime", "quantify__coverm__genome__run"),
        mem_mb=esc("mem_mb", "quantify__coverm__genome__run"),
        cpus_per_task=esc("cpus", "quantify__coverm__genome__run"),
        slurm_partition=esc("partition", "quantify__coverm__genome__run"),
        gres=lambda wc, attempt: f"{get_resources(wc, attempt, 'quantify__coverm__genome__run')['nvme']}",
        attempt=esc("attempt", "quantify__coverm__genome__run"),
    log:
        COVERM / "genome" / f"{LIBRARY}.log",
    benchmark:
        COVERM / "genome" / "benchmark" / f"{LIBRARY}.tsv"
    params:
        settings=params["quantify"]["coverm"]["genome"],
        methods=coverm_methods("genome"),
        filters=coverm_filters("genome"),
    shell:
        """
        exec 2> {log}
        debug "library={wildcards.sample_id}.{wildcards.library_id} methods={params.methods} separator={params.settings[separator]} min_covered_fraction={params.settings[min_covered_fraction]} filters={params.filters}"

        # The separator splits a contig id into genome and contig
        samtools view -1 -F 4 -T {input.catalogue} {input.alignment} \
            | coverm genome -b /dev/stdin -m {params.methods} -s {params.settings[separator]} \
                --min-covered-fraction {params.settings[min_covered_fraction]} {params.filters} \
            > {output}
        """


rule quantify__coverm__genome_aggregate:
    """The genome-level values of one method for all libraries: a row per MAG, a column per library"""
    input:
        coverm_library_tables("genome"),
    output:
        COVERM / "genome.{method}.tsv",
    log:
        COVERM / "genome.{method}.log",
    benchmark:
        COVERM / "benchmark_genome.{method}.tsv"
    container:
        docker["quantify"]
    params:
        script_folder=SCRIPT_FOLDER,
        methods=",".join(coverm_methods("genome")),
    threads: esc("cpus", "quantify__coverm__genome_aggregate")
    resources:
        runtime=esc("runtime", "quantify__coverm__genome_aggregate"),
        mem_mb=esc("mem_mb", "quantify__coverm__genome_aggregate"),
        cpus_per_task=esc("cpus", "quantify__coverm__genome_aggregate"),
        slurm_partition=esc("partition", "quantify__coverm__genome_aggregate"),
        gres=lambda wc, attempt: f"{get_resources(wc, attempt, 'quantify__coverm__genome_aggregate')['nvme']}",
        attempt=esc("attempt", "quantify__coverm__genome_aggregate"),
    shell:
        """
        exec > {log} 2>&1
        debug "method={wildcards.method} output={output}"
        Rscript --vanilla {params.script_folder}/coverm_wide_table.R {output} {wildcards.method} {params.methods} {input}
        """


rule quantify__coverm__genome:
    """Run genome-level CoverM for every configured method"""
    input:
        expand(COVERM / "genome.{method}.tsv", method=coverm_methods("genome")),


rule quantify__coverm__contig__run:
    """CoverM values of the catalogue's contigs in one library: one table with a column per method"""
    input:
        alignment=MAG_CRAM,
        index=MAG_CRAI,
        catalogue=MAG_CATALOGUE,
        fai=MAG_CATALOGUE_FAI,
    output:
        COVERM / "contig" / f"{LIBRARY}.tsv",
    container:
        docker["quantify"]
    threads: esc("cpus", "quantify__coverm__contig__run")
    resources:
        runtime=esc("runtime", "quantify__coverm__contig__run"),
        mem_mb=esc("mem_mb", "quantify__coverm__contig__run"),
        cpus_per_task=esc("cpus", "quantify__coverm__contig__run"),
        slurm_partition=esc("partition", "quantify__coverm__contig__run"),
        gres=lambda wc, attempt: f"{get_resources(wc, attempt, 'quantify__coverm__contig__run')['nvme']}",
        attempt=esc("attempt", "quantify__coverm__contig__run"),
    log:
        COVERM / "contig" / f"{LIBRARY}.log",
    benchmark:
        COVERM / "contig" / "benchmark" / f"{LIBRARY}.tsv"
    params:
        methods=coverm_methods("contig"),
        filters=coverm_filters("contig"),
    shell:
        """
        exec 2> {log}
        debug "library={wildcards.sample_id}.{wildcards.library_id} methods={params.methods} filters={params.filters}"
        samtools view -1 -F 4 -T {input.catalogue} {input.alignment} \
            | coverm contig -b /dev/stdin -m {params.methods} {params.filters} \
            > {output}
        """


rule quantify__coverm__contig_aggregate:
    """The contig-level values of one method for all libraries: a row per contig, a column per library"""
    input:
        coverm_library_tables("contig"),
    output:
        COVERM / "contig.{method}.tsv",
    log:
        COVERM / "contig.{method}.log",
    benchmark:
        COVERM / "benchmark_contig.{method}.tsv"
    container:
        docker["quantify"]
    params:
        script_folder=SCRIPT_FOLDER,
        methods=",".join(coverm_methods("contig")),
    threads: esc("cpus", "quantify__coverm__contig_aggregate")
    resources:
        runtime=esc("runtime", "quantify__coverm__contig_aggregate"),
        mem_mb=esc("mem_mb", "quantify__coverm__contig_aggregate"),
        cpus_per_task=esc("cpus", "quantify__coverm__contig_aggregate"),
        slurm_partition=esc("partition", "quantify__coverm__contig_aggregate"),
        gres=lambda wc, attempt: f"{get_resources(wc, attempt, 'quantify__coverm__contig_aggregate')['nvme']}",
        attempt=esc("attempt", "quantify__coverm__contig_aggregate"),
    shell:
        """
        exec > {log} 2>&1
        debug "method={wildcards.method} output={output}"
        Rscript --vanilla {params.script_folder}/coverm_wide_table.R {output} {wildcards.method} {params.methods} {input}
        """


rule quantify__coverm__contig:
    """Run contig-level CoverM for every configured method"""
    input:
        expand(COVERM / "contig.{method}.tsv", method=coverm_methods("contig")),


rule quantify__coverm:
    """Aggregate contig- and genome-level CoverM results"""
    input:
        rules.quantify__coverm__contig.input,
        rules.quantify__coverm__genome.input,
