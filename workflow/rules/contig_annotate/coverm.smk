rule contig_annotate__coverm__run:
    """CoverM values of the contigs of one assembly in one library: one table with a column per method

    As quantify__coverm__contig__run, which does it for the contigs of the MAG catalogue. featureCounts counts the
    reads in the genes of the same assembly.
    """
    input:
        ASSEMBLY_MAPPING / f"{{assembly_id}}.{LIBRARY}.{ALIGN_EXT}",
    output:
        CONTIG_COVERM / "{assembly_id}" / f"{LIBRARY}.tsv",
    log:
        CONTIG_COVERM / "{assembly_id}" / f"{LIBRARY}.log",
    benchmark:
        CONTIG_COVERM / "{assembly_id}" / "benchmark" / f"{LIBRARY}.tsv"
    container:
        docker["quantify"]
    threads: esc("cpus", "contig_annotate__coverm__run")
    resources:
        runtime=esc("runtime", "contig_annotate__coverm__run"),
        mem_mb=esc("mem_mb", "contig_annotate__coverm__run"),
        cpus_per_task=esc("cpus", "contig_annotate__coverm__run"),
        slurm_partition=esc("partition", "contig_annotate__coverm__run"),
        gres=lambda wc, attempt: f"{get_resources(wc, attempt, 'contig_annotate__coverm__run')['nvme']}",
        attempt=esc("attempt", "contig_annotate__coverm__run"),
    params:
        methods=coverm_methods("assembly"),
        filters=coverm_filters("assembly"),
    shell:
        """
        exec 2> {log}
        debug "assembly_id={wildcards.assembly_id} library={wildcards.sample_id}.{wildcards.library_id} methods={params.methods} filters={params.filters}"
        samtools view -u -F 4 {input} \
            | coverm contig -b /dev/stdin -m {params.methods} {params.filters} \
            > {output}
        """


rule contig_annotate__coverm__aggregate:
    """The values of one method for one assembly: a row per contig, a column per library that belongs to the assembly"""
    input:
        coverm_assembly_tables,
    output:
        CONTIG_COVERM / "{assembly_id}.{method}.tsv",
    log:
        CONTIG_COVERM / "{assembly_id}.{method}.log",
    benchmark:
        CONTIG_COVERM / "benchmark/{assembly_id}.{method}.tsv"
    container:
        docker["quantify"]
    params:
        script_folder=SCRIPT_FOLDER,
        methods=",".join(coverm_methods("assembly")),
    threads: esc("cpus", "contig_annotate__coverm__aggregate")
    resources:
        runtime=esc("runtime", "contig_annotate__coverm__aggregate"),
        mem_mb=esc("mem_mb", "contig_annotate__coverm__aggregate"),
        cpus_per_task=esc("cpus", "contig_annotate__coverm__aggregate"),
        slurm_partition=esc("partition", "contig_annotate__coverm__aggregate"),
        gres=lambda wc, attempt: f"{get_resources(wc, attempt, 'contig_annotate__coverm__aggregate')['nvme']}",
        attempt=esc("attempt", "contig_annotate__coverm__aggregate"),
    shell:
        """
        exec > {log} 2>&1
        debug "assembly_id={wildcards.assembly_id} method={wildcards.method} output={output}"
        Rscript --vanilla {params.script_folder}/coverm_wide_table.R {output} {wildcards.method} {params.methods} {input}
        """


rule contig_annotate__coverm:
    """Quantify the contigs of every assembly with CoverM, for every configured method"""
    input:
        expand(
            CONTIG_COVERM / "{assembly_id}.{method}.tsv",
            assembly_id=ASSEMBLIES,
            method=coverm_methods("assembly"),
        ),
