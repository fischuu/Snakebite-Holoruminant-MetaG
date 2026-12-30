# Binette refines the bins of all binners as MAGScoT does, but judges them with CheckM2 instead of marker genes. Which of the
# two runs is set by refiner in config.yaml. Binette takes the table of bins and the proteins that are made for MAGScoT
# (assemble__magscot__merge_contig_to_bin and assemble__magscot__prodigal). Everything of one assembly stays in this folder:
_BINETTE_RUN = BINETTE / "{assembly_id}"


rule assemble__binette__run:
    """Refine the bins of one assembly with Binette, which combines overlapping bins and keeps the best by CheckM2

    An assembly without bins is no reason to stop the pipeline: the rule then goes on with empty tables, and a WARNING
    in the log.
    """
    input:
        contigs=CONTIGS,
        contigs_to_bin=refiner_bin_table(
            params["assemble"],
            _MAGSCOT_RUN / "contigs_to_bin.tsv",
            _MAGSCOT_RUN / "contigs_to_bin.semibin2.tsv",
        ),
        proteins=_MAGSCOT_RUN / "prodigal.faa",
        reference_data=features["databases"]["checkm2"],
    output:
        contigs_to_bin=_BINETTE_RUN / "final_contig_to_bin.tsv",
        quality=_BINETTE_RUN / "final_bins_quality_reports.tsv",
        input_quality=directory(_BINETTE_RUN / "input_bins_quality_reports"),
    log:
        _BINETTE_RUN / "binette.log",
    benchmark:
        _BINETTE_RUN / "benchmark_run.tsv"
    container:
        docker["binette"]
    params:
        settings=params["assemble"]["binette"],
        folder=lambda w: BINETTE / w.assembly_id,
    threads: esc("cpus", "assemble__binette__run")
    resources:
        runtime=esc("runtime", "assemble__binette__run"),
        mem_mb=esc("mem_mb", "assemble__binette__run"),
        cpus_per_task=esc("cpus", "assemble__binette__run"),
        slurm_partition=esc("partition", "assemble__binette__run"),
        gres=lambda wc, attempt: f"{get_resources(wc, attempt, 'assemble__binette__run')['nvme']}",
        attempt=esc("attempt", "assemble__binette__run"),
    shell:
        """
        try_log={log}.try{resources.attempt}
        exec > "$try_log" 2>&1
        debug "assembly_id={wildcards.assembly_id} threads={threads} settings={params.settings}"

        if [ ! -s {input.contigs_to_bin} ]; then
            echo "WARNING: no binner found a bin in this assembly, so Binette has nothing to refine"
            touch {output.contigs_to_bin} {output.quality}
            mkdir -p {output.input_quality}
            mv "$try_log" {log}
            exit 0
        fi

        # Binette wants one table per binner: contig, bin. The name of the file is the name of the binner in its results
        job_tmp work {params.folder}/tables.XXXXXX
        awk -F '\t' -v OFS='\t' -v folder="$work" '{{ print $2, $1 > (folder "/" $3 ".tsv") }}' {input.contigs_to_bin}

        # What a failed attempt has computed is used again if its input was the same. Without --force, Binette stops
        # if it was another one
        binette --contig2bin_tables "$work"/*.tsv --contigs {input.contigs} --proteins {input.proteins} \
            --checkm2_db {input.reference_data} --outdir {params.folder} --threads {threads} \
            --min_completeness {params.settings[min_completeness]} \
            --max_contamination {params.settings[max_contamination]} \
            --contamination_weight {params.settings[contamination_weight]} \
            --no-write-fasta-bins --no-progress --force {params.settings[extra]}

        if [ ! -s {output.contigs_to_bin} ]; then
            echo "WARNING: Binette found no bin that is good enough, so this assembly has no bins"
        fi
        rm -rf {params.folder}/temporary_files
        mv "$try_log" {log}
        """


rule assemble__binette__label_contigs:
    """Write the refined bin into the contig ids, keeping only the contigs that are in a bin"""
    input:
        contigs=CONTIGS,
        refined=_BINETTE_RUN / "final_contig_to_bin.tsv",
    output:
        table=_BINETTE_RUN / "binette.reformat.tsv",
        binned_contigs=BINETTE / "{assembly_id}.fa.gz",
    log:
        _BINETTE_RUN / "binette.rename.log",
    benchmark:
        _BINETTE_RUN / "benchmark_rename.tsv"
    container:
        docker["assemble"]
    threads: esc("cpus", "assemble__binette__label_contigs")
    resources:
        runtime=esc("runtime", "assemble__binette__label_contigs"),
        mem_mb=esc("mem_mb", "assemble__binette__label_contigs"),
        cpus_per_task=esc("cpus", "assemble__binette__label_contigs"),
        slurm_partition=esc("partition", "assemble__binette__label_contigs"),
        gres=lambda wc, attempt: f"{get_resources(wc, attempt, 'assemble__binette__label_contigs')['nvme']}",
        attempt=esc("attempt", "assemble__binette__label_contigs"),
    params:
        script_folder=SCRIPT_FOLDER,
        compression=COMPRESSION,
    shell:
        """
        exec 2> {log}
        debug "assembly_id={wildcards.assembly_id} refined={input.refined} binned_contigs={output.binned_contigs}"
        python {params.script_folder}/label_binned_contigs.py {input.refined} {output.table} <(zcat {input.contigs}) \
            | pigz -{params.compression} > {output.binned_contigs}
        """


rule assemble__binette:
    """Run Binette for every assembly"""
    input:
        expand(BINETTE / "{assembly_id}.fa.gz", assembly_id=ASSEMBLIES),
