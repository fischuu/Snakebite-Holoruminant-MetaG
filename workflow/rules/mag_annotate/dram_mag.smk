# DRAM per assembly gets no taxonomy of GTDB-Tk, as that is only made for the dereplicated genomes (mag_annotate__dram)

_DRAM_ASSEMBLY = DRAMMAG / "{assembly_id}"
_DRAM_ASSEMBLY_TABLES = _DRAM_ASSEMBLY / "annotate"


rule mag_annotate__dram_mag__annotate:
    """Annotate the binned contigs of one assembly with DRAM

    DRAM drops contigs under 2500 bp, and stops with an error if none is left, as for an assembly without bins. That's no
    reason to stop the pipeline, so the rules then go on with empty tables.
    """
    input:
        contigs=MAGSCOT / "{assembly_id}.fa.gz",
        reference_data=features["databases"]["dram"],
    output:
        _DRAM_ASSEMBLY_TABLES / "annotations.tsv",
        _DRAM_ASSEMBLY_TABLES / "trnas.tsv",
        _DRAM_ASSEMBLY_TABLES / "rrnas.tsv",
    log:
        _DRAM_ASSEMBLY / "annotate_{assembly_id}.log",
    benchmark:
        _DRAM_ASSEMBLY / "benchmark_annotate.tsv"
    container:
        docker["dram"]
    params:
        dram_config=config["dram-config"],
        tables=lambda wildcards: DRAMMAG / wildcards.assembly_id / "annotate",
        min_contig_size=2500,
    threads: esc("cpus", "mag_annotate__dram_mag__annotate")
    resources:
        runtime=esc("runtime", "mag_annotate__dram_mag__annotate"),
        mem_mb=esc("mem_mb", "mag_annotate__dram_mag__annotate"),
        cpus_per_task=esc("cpus", "mag_annotate__dram_mag__annotate"),
        slurm_partition=esc("partition", "mag_annotate__dram_mag__annotate"),
        gres=lambda wc, attempt: f"{get_resources(wc, attempt, 'mag_annotate__dram_mag__annotate')['nvme']}",
        attempt=esc("attempt", "mag_annotate__dram_mag__annotate"),
    shell:
        """
        exec > {log} 2>&1
        rm -rf {params.tables}

        n_contigs=$(zcat {input.contigs} | awk -v shortest={params.min_contig_size} \
            '/^>/ {{ n += (size >= shortest); size = 0; next }} {{ size += length($0) }} END {{ print n + (size >= shortest) }}')
        if [ "$n_contigs" -eq 0 ]; then
            echo "WARNING: {input.contigs} has no contig of {params.min_contig_size} bp or more, so DRAM has nothing to annotate."
            echo "If the file is empty, this assembly has no bins."
            mkdir -p {params.tables}
            touch {output}
            exit 0
        fi

        # DRAM starts tRNAscan-SE, which looks up $TMPDIR itself. On a cluster that can be a folder of the SLURM job
        # that the container doesn't see, and DRAM then stops at tRNAscan-SE. So it gets a folder of this job's own,
        # which is removed however the job ends (job_tmp is a function of shell.prefix in the Snakefile).
        job_tmp sys_tmp_dir "/tmp/dram_mag.{wildcards.assembly_id}.XXXXXX"
        export TMPDIR="$sys_tmp_dir"

        echo "Hostname: $(hostname)"
        echo "Temporary directory: $TMPDIR"
        df -h

        debug "assembly_id={wildcards.assembly_id} dram_config={params.dram_config} reference_data={input.reference_data} threads={threads}"
        DRAM.py annotate -i {input.contigs} -o {params.tables} --threads {threads} \
            --min_contig_size {params.min_contig_size} --config_loc {params.dram_config}

        # DRAM skips a table when it finds nothing of that kind (e.g. no tRNAs), but the
        # rules after this one read all three.
        for table in annotations.tsv trnas.tsv rrnas.tsv; do
            if [ ! -f "{params.tables}/$table" ]; then
                echo "DRAM wrote no $table: leaving an empty file"
                touch "{params.tables}/$table"
            fi
        done
        """


rule mag_annotate__fix_dram_mag_annotations_scaffold:
    """Patch up DRAM's annotation table (see fix_annotations.py) before distillation"""
    input:
        _DRAM_ASSEMBLY_TABLES / "annotations.tsv",
    output:
        _DRAM_ASSEMBLY_TABLES / "annotations.fixed.tsv",
    log:
        DRAMMAG / "{assembly_id}_fix_annotation.log",
    benchmark:
        _DRAM_ASSEMBLY / "benchmark_fix_annotation.tsv"
    container:
        docker["assemble"]
    params:
        script_folder=SCRIPT_FOLDER,
    threads: esc("cpus", "mag_annotate__fix_dram_mag_annotations_scaffold")
    resources:
        runtime=esc("runtime", "mag_annotate__fix_dram_mag_annotations_scaffold"),
        mem_mb=esc("mem_mb", "mag_annotate__fix_dram_mag_annotations_scaffold"),
        cpus_per_task=esc("cpus", "mag_annotate__fix_dram_mag_annotations_scaffold"),
        slurm_partition=esc("partition", "mag_annotate__fix_dram_mag_annotations_scaffold"),
        gres=lambda wc, attempt: f"{get_resources(wc, attempt, 'mag_annotate__fix_dram_mag_annotations_scaffold')['nvme']}",
        attempt=esc("attempt", "mag_annotate__fix_dram_mag_annotations_scaffold"),
    shell:
        """
        exec > {log} 2>&1
        debug "input={input} output={output}"
        python {params.script_folder}/fix_annotations.py {input} {output}
        """


rule mag_annotate__dram_mag__distill:
    """Summarize the annotated contigs of one assembly into DRAM's genome/metabolism reports"""
    input:
        annotations=_DRAM_ASSEMBLY_TABLES / "annotations.fixed.tsv",
        trnas=_DRAM_ASSEMBLY_TABLES / "trnas.tsv",
        rrnas=_DRAM_ASSEMBLY_TABLES / "rrnas.tsv",
        reference_data=features["databases"]["dram"],
    output:
        _DRAM_ASSEMBLY / "genome_stats.tsv",
        _DRAM_ASSEMBLY / "metabolism_summary.xlsx",
        _DRAM_ASSEMBLY / "product.tsv",
    log:
        _DRAM_ASSEMBLY / "distill.log2",
    benchmark:
        _DRAM_ASSEMBLY / "benchmark_distill.tsv"
    container:
        docker["dram"]
    threads: esc("cpus", "mag_annotate__dram_mag__distill")
    resources:
        runtime=esc("runtime", "mag_annotate__dram_mag__distill"),
        mem_mb=esc("mem_mb", "mag_annotate__dram_mag__distill"),
        cpus_per_task=esc("cpus", "mag_annotate__dram_mag__distill"),
        slurm_partition=esc("partition", "mag_annotate__dram_mag__distill"),
        gres=lambda wc, attempt: f"{get_resources(wc, attempt, 'mag_annotate__dram_mag__distill')['nvme']}",
        attempt=esc("attempt", "mag_annotate__dram_mag__distill"),
    params:
        dram_config=config["dram-config"],
        assembly_folder=lambda wildcards: DRAMMAG / wildcards.assembly_id,
    shell:
        """
        exec > {log} 2>&1
        workdir={params.assembly_folder}/distill_tmp
        debug "assembly_id={wildcards.assembly_id} dram_config={params.dram_config} workdir=$workdir threads={threads}"

        # DRAM wants to create its output folder itself
        rm -rf "$workdir"

        if [ ! -s {input.annotations} ]; then
            echo "WARNING: DRAM had no contigs to annotate in this assembly, so there is nothing to summarize"
            touch {output}
            exit 0
        fi

        # DRAM writes no table when it finds no tRNAs or no rRNAs, and the annotate rule leaves an empty file then.
        # distill can't read an empty file, so it only gets the tables that have something in them. genome_stats.tsv
        # then has no columns for what's missing.
        tables=""
        if [ -s {input.trnas} ]; then
            tables="$tables --trna_path {input.trnas}"
        else
            echo "No tRNAs were found, so distill gets no table of them"
        fi
        if [ -s {input.rrnas} ]; then
            tables="$tables --rrna_path {input.rrnas}"
        else
            echo "No rRNAs were found, so distill gets no table of them"
        fi

        DRAM.py distill -i {input.annotations} -o "$workdir" $tables --config_loc {params.dram_config}

        mv "$workdir"/* {params.assembly_folder}/
        rm -rf "$workdir"
        """


rule mag_annotate__dram_mags:
    """Run DRAM over the binned contigs of every assembly, so the bins before dereplication"""
    input:
        expand(_DRAM_ASSEMBLY / "genome_stats.tsv", assembly_id=ASSEMBLIES),


rule mag_annotate__dram_mag:
    """The same as mag_annotate__dram_mags, under the name that the rules of this tool have (<module>__<tool>)"""
    input:
        rules.mag_annotate__dram_mags.input,
