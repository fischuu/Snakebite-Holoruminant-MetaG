rule mag_annotate__proteinortho:
    """Run Proteinortho over the proteins that Bakta found in each assembly

    Assemblies without proteins, such as those without bins, are left out. With fewer than two others there is nothing to
    compare, and the table then has only a header.
    """
    input:
        faa=expand(BAKTAMAG / "bakta_{assembly_id}.faa", assembly_id=ASSEMBLIES),
    output:
        tsv=PROTEINORTHO / "proteinortho.proteinortho.tsv",
    log:
        PROTEINORTHO / "proteinortho.log",
    benchmark:
        PROTEINORTHO / "benchmark.tsv"
    container:
        docker["mag_annotate"]
    threads: esc("cpus", "mag_annotate__proteinortho")
    resources:
        runtime=esc("runtime", "mag_annotate__proteinortho"),
        mem_mb=esc("mem_mb", "mag_annotate__proteinortho"),
        cpus_per_task=esc("cpus", "mag_annotate__proteinortho"),
        slurm_partition=esc("partition", "mag_annotate__proteinortho"),
        gres=lambda wc, attempt: f"{get_resources(wc, attempt, 'mag_annotate__proteinortho')['nvme']}",
        attempt=esc("attempt", "mag_annotate__proteinortho"),
    params:
        outdir=PROTEINORTHO,
    shell:
        """
        debug "threads={threads} outdir={params.outdir} faa_count=$(echo {input.faa} | wc -w)" 2>> {log}

        mkdir -p {params.outdir}

        with_proteins=""
        n=0
        for faa in {input.faa}; do
            if [ -s "$faa" ]; then
                with_proteins="$with_proteins $faa"
                n=$((n + 1))
            else
                echo "WARNING: $faa has no proteins, so it is left out" >> {log}
            fi
        done
        if [ "$n" -lt 2 ]; then
            echo "WARNING: $n assemblies have proteins, and Proteinortho needs at least 2 to compare" >> {log}
            printf '# Species\tGenes\tAlg.-Conn.\n' > {output.tsv}
            exit 0
        fi

        proteinortho $with_proteins \
            -cpus={threads} \
            -project=proteinortho \
            2>> {log} 1>&2

        mv proteinortho.* {params.outdir}
        """
