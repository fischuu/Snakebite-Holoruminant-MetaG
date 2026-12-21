rule mag_annotate__proteinortho__run:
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
    threads: esc("cpus", "mag_annotate__proteinortho__run")
    resources:
        runtime=esc("runtime", "mag_annotate__proteinortho__run"),
        mem_mb=esc("mem_mb", "mag_annotate__proteinortho__run"),
        cpus_per_task=esc("cpus", "mag_annotate__proteinortho__run"),
        slurm_partition=esc("partition", "mag_annotate__proteinortho__run"),
        gres=lambda wc, attempt: f"{get_resources(wc, attempt, 'mag_annotate__proteinortho__run')['nvme']}",
        attempt=esc("attempt", "mag_annotate__proteinortho__run"),
    params:
        outdir=PROTEINORTHO,
    shell:
        """
        exec > {log} 2>&1
        debug "threads={threads} outdir={params.outdir} faa_count=$(echo {input.faa} | wc -w)"

        mkdir -p {params.outdir}

        # Proteinortho writes its results into the folder it is started in, and its search databases next to the
        # proteins. So it runs in a folder of this job's own, on links to the proteins. The folder is removed however
        # the job ends (job_tmp is a function of shell.prefix in the Snakefile), and nothing of a failed attempt
        # is left in the project folder for the next one to find.
        job_tmp work {params.outdir}/work.XXXXXX
        with_proteins=()
        n=0
        for faa in {input.faa}; do
            if [ -s "$faa" ]; then
                ln -s "$(realpath "$faa")" "$work/$(basename "$faa")"
                with_proteins+=("$(basename "$faa")")
                n=$((n + 1))
            else
                echo "WARNING: $faa has no proteins, so it is left out"
            fi
        done
        if [ "$n" -lt 2 ]; then
            echo "WARNING: $n assemblies have proteins, and Proteinortho needs at least 2 to compare"
            printf '# Species\tGenes\tAlg.-Conn.\n' > {output.tsv}
            exit 0
        fi

        # In the order of the assemblies, as before, so that the columns of the table keep their order
        (
            cd "$work"
            proteinortho "${{with_proteins[@]}}" -cpus={threads} -project=proteinortho
        )
        mv "$work"/proteinortho.* {params.outdir}/
        """


rule mag_annotate__proteinortho:
    """Run Proteinortho over the proteins of all assemblies"""
    input:
        rules.mag_annotate__proteinortho__run.output,
