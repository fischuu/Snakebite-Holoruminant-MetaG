rule mag_annotate__phylophlan__run:
    """Assign every dereplicated genome to its closest species-level genome bin (SGB) with PhyloPhlAn"""
    input:
        MAG_GENOMES,
    output:
        folder=directory(PHYLOPHLAN / "SGB"),
        result=PHYLOPHLAN / "SGB" / "SGB.tsv",
    log:
        PHYLOPHLAN / "phylophlan_sgb.log",
    benchmark:
        PHYLOPHLAN / "benchmark/phylophlan_sgb.tsv"
    threads: esc("cpus", "mag_annotate__phylophlan__run")
    resources:
        runtime=esc("runtime", "mag_annotate__phylophlan__run"),
        mem_mb=esc("mem_mb", "mag_annotate__phylophlan__run"),
        cpus_per_task=esc("cpus", "mag_annotate__phylophlan__run"),
        slurm_partition=esc("partition", "mag_annotate__phylophlan__run"),
        gres=lambda wc, attempt: f"{get_resources(wc, attempt, 'mag_annotate__phylophlan__run')['nvme']}",
        attempt=esc("attempt", "mag_annotate__phylophlan__run"),
    container:
        docker["mag_annotate"]
    params:
        result=PHYLOPHLAN / "SGB" / "SGB",
        database=phylophlan_sgb_database("name"),
        database_folder=phylophlan_sgb_database("folder"),
    shell:
        """
        exec > {log} 2>&1
        debug "input={input} threads={threads} result={params.result} database={params.database_folder}/{params.database}"

        mkdir -p {output.folder}

        phylophlan_assign_sgbs -i {input} \
                               -d {params.database} \
                               --database_folder {params.database_folder} \
                               -e fa.gz \
                               -o {params.result} \
                               --nproc {threads} \
                               --verbose \
                               --overwrite
        """


rule mag_annotate__phylophlan:
    """Place every dereplicated genome with PhyloPhlAn"""
    input:
        rules.mag_annotate__phylophlan__run.output,
