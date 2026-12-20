_DRAM_TABLES = DRAM / "annotate"


rule mag_annotate__dram__annotate:
    """Annotate the dereplicated genome catalogue with DRAM"""
    input:
        catalogue=MAG_CATALOGUE,
        taxonomy=GTDBTK / "gtdbtk.summary.tsv",
        reference_data=features["databases"]["dram"],
    output:
        _DRAM_TABLES / "annotations.tsv",
        _DRAM_TABLES / "trnas.tsv",
        _DRAM_TABLES / "rrnas.tsv",
        _DRAM_TABLES / "genes.faa",
    log:
        DRAM / "annotate.log",
    benchmark:
        DRAM / "benchmark_annotate.tsv"
    container:
        docker["dram"]
    params:
        dram_config=config["dram-config"],
    threads: esc("cpus", "mag_annotate__dram__annotate")
    resources:
        runtime=esc("runtime", "mag_annotate__dram__annotate"),
        mem_mb=esc("mem_mb", "mag_annotate__dram__annotate"),
        cpus_per_task=esc("cpus", "mag_annotate__dram__annotate"),
        slurm_partition=esc("partition", "mag_annotate__dram__annotate"),
        gres=lambda wc, attempt: f"{get_resources(wc, attempt, 'mag_annotate__dram__annotate')['nvme']}",
        attempt=esc("attempt", "mag_annotate__dram__annotate"),
    shell:
        """
        exec > {log} 2>&1
        debug "dram_config={params.dram_config} reference_data={input.reference_data} threads={threads}"
        rm -rf {_DRAM_TABLES}

        # DRAM starts tRNAscan-SE, which looks up $TMPDIR itself. On a cluster that can be a folder of the SLURM job
        # that the container doesn't see, so it gets a folder of this job's own, which is removed however the job
        # ends (job_tmp is a function of shell.prefix in the Snakefile).
        job_tmp sys_tmp_dir "/tmp/dram.XXXXXX"
        export TMPDIR="$sys_tmp_dir"

        echo "host: $(hostname)"
        echo "TMPDIR: $TMPDIR"
        df -h

        DRAM.py annotate -i {input.catalogue} -o {_DRAM_TABLES} --threads {threads} \
            --gtdb_taxonomy {input.taxonomy} --config_loc {params.dram_config}

        # DRAM skips a table when it finds nothing of that kind (e.g. no tRNAs), but the
        # rules after this one read all three.
        for table in annotations.tsv trnas.tsv rrnas.tsv; do
            if [ ! -f "{_DRAM_TABLES}/$table" ]; then
                echo "DRAM wrote no $table: leaving an empty file"
                touch "{_DRAM_TABLES}/$table"
            fi
        done
        """


rule mag_annotate__fix_dram_annotations_scaffold:
    """Patch up DRAM's annotation table (see fix_annotations.py) before distillation"""
    input:
        _DRAM_TABLES / "annotations.tsv",
    output:
        _DRAM_TABLES / "annotations.fixed.tsv",
    log:
        DRAM / "fix_annotation.log",
    benchmark:
        DRAM / "benchmark_fix_annotation.tsv"
    container:
        docker["assemble"]
    params:
        script_folder=SCRIPT_FOLDER,
    threads: esc("cpus", "mag_annotate__fix_dram_annotations_scaffold")
    resources:
        runtime=esc("runtime", "mag_annotate__fix_dram_annotations_scaffold"),
        mem_mb=esc("mem_mb", "mag_annotate__fix_dram_annotations_scaffold"),
        cpus_per_task=esc("cpus", "mag_annotate__fix_dram_annotations_scaffold"),
        slurm_partition=esc("partition", "mag_annotate__fix_dram_annotations_scaffold"),
        gres=lambda wc, attempt: f"{get_resources(wc, attempt, 'mag_annotate__fix_dram_annotations_scaffold')['nvme']}",
        attempt=esc("attempt", "mag_annotate__fix_dram_annotations_scaffold"),
    shell:
        """
        exec > {log} 2>&1
        debug "input={input} output={output}"
        python {params.script_folder}/fix_annotations.py {input} {output}
        """


rule mag_annotate__dram__distill:
    """Summarize the annotated genomes into DRAM's genome/metabolism reports"""
    input:
        annotations=_DRAM_TABLES / "annotations.fixed.tsv",
        trnas=_DRAM_TABLES / "trnas.tsv",
        rrnas=_DRAM_TABLES / "rrnas.tsv",
        reference_data=features["databases"]["dram"],
    output:
        DRAM / "genome_stats.tsv",
        DRAM / "metabolism_summary.xlsx",
        DRAM / "product.html",
        DRAM / "product.tsv",
    log:
        DRAM / "distill.log2",
    benchmark:
        DRAM / "benchmark_distill.tsv"
    container:
        docker["dram"]
    threads: esc("cpus", "mag_annotate__dram__distill")
    resources:
        runtime=esc("runtime", "mag_annotate__dram__distill"),
        mem_mb=esc("mem_mb", "mag_annotate__dram__distill"),
        cpus_per_task=esc("cpus", "mag_annotate__dram__distill"),
        slurm_partition=esc("partition", "mag_annotate__dram__distill"),
        gres=lambda wc, attempt: f"{get_resources(wc, attempt, 'mag_annotate__dram__distill')['nvme']}",
        attempt=esc("attempt", "mag_annotate__dram__distill"),
    params:
        dram_config=config["dram-config"],
    shell:
        """
        exec > {log} 2>&1
        workdir={DRAM}/distill_tmp
        debug "dram_config={params.dram_config} workdir=$workdir threads={threads}"

        # DRAM wants to create its output folder itself
        rm -rf "$workdir"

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

        mv "$workdir"/* {DRAM}/
        rm -rf "$workdir"
        """


rule mag_annotate__dram:
    """Run DRAM annotation and distillation over the dereplicated genome catalogue"""
    input:
        rules.mag_annotate__dram__distill.output,
