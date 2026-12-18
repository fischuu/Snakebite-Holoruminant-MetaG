rule mag_annotate__phylophlan:
    """
    Run phylophlan for the dereplicated genomes
    """
    input:
        MAG_GENOMES,
    output:
        folder=directory(PHYLOPHLAN / "SGB"),
        result=PHYLOPHLAN / "SGB" / "SGB.tsv",
    log:
        PHYLOPHLAN / "phylophlan_sgb.log",
    benchmark:
        PHYLOPHLAN / "benchmark/phylophlan_sgb.tsv"
    threads: esc("cpus", "mag_annotate__phylophlan")
    resources:
        runtime=esc("runtime", "mag_annotate__phylophlan"),
        mem_mb=esc("mem_mb", "mag_annotate__phylophlan"),
        cpus_per_task=esc("cpus", "mag_annotate__phylophlan"),
        slurm_partition=esc("partition", "mag_annotate__phylophlan"),
        gres=lambda wc, attempt: f"{get_resources(wc, attempt, 'mag_annotate__phylophlan')['nvme']}",
        attempt=esc("attempt", "mag_annotate__phylophlan"),
    container:
        docker["mag_annotate"]
    params:
        result=PHYLOPHLAN / "SGB" / "SGB",
        database=phylophlan_sgb_database("name"),
        database_folder=phylophlan_sgb_database("folder"),
    shell:
        """
            echo Running Phylophlan on $(hostname) 2>> {log} 1>&2
            debug "input={input} threads={threads} result={params.result} database={params.database_folder}/{params.database}" 2>> {log}

            mkdir -p {output.folder}

            phylophlan_assign_sgbs -i {input} \
                                   -d {params.database} \
                                   --database_folder {params.database_folder} \
                                   -e fa.gz \
                                   -o {params.result} \
                                   --nproc {threads} \
                                   --verbose \
                                   --overwrite \
                                   2>> {log} 1>&2

      """
