_BIN_FILES = DREP / "separated_bins"


rule assemble__drep__split_bins:
    """Write every refined bin of all assemblies to its own FASTA, the way dRep takes its genomes"""
    input:
        expand(MAGSCOT / "{assembly_id}.fa.gz", assembly_id=ASSEMBLIES),
    output:
        directory(_BIN_FILES),
    log:
        DREP / "separate_bins.log",
    benchmark:
        DREP / "benchmark/separate_bins.tsv"
    container:
        docker["assemble"]
    threads: esc("cpus", "assemble__drep__split_bins")
    resources:
        runtime=esc("runtime", "assemble__drep__split_bins"),
        mem_mb=esc("mem_mb", "assemble__drep__split_bins"),
        cpus_per_task=esc("cpus", "assemble__drep__split_bins"),
        slurm_partition=esc("partition", "assemble__drep__split_bins"),
        gres=lambda wc, attempt: f"{get_resources(wc, attempt, 'assemble__drep__split_bins')['nvme']}",
        attempt=esc("attempt", "assemble__drep__split_bins"),
    params:
        script_folder=SCRIPT_FOLDER,
    shell:
        """
        exec > {log} 2>&1
        debug "bin_files={output} assemblies=$(echo {input} | wc -w)"
        bash {params.script_folder}/split_bins.sh {output} {input}
        """


rule assemble__checkm2__bins:
    """Completeness and contamination of every bin with CheckM2, as the table that dRep takes with --genomeInfo

    Only needed with assemble: drep: quality: checkm2 in the params file. dRep then chooses the genomes of the catalogue
    by the numbers of the tool that judges the MAGs in mag_annotate, and doesn't run its CheckM 1.
    """
    input:
        bins=_BIN_FILES,
        reference_data=features["databases"]["checkm2"],
    output:
        BIN_QUALITY,
    log:
        DREP / "checkm2_bins.log",
    benchmark:
        DREP / "benchmark/checkm2_bins.tsv"
    container:
        docker["checkm2"]
    threads: esc("cpus", "assemble__checkm2__bins")
    resources:
        runtime=esc("runtime", "assemble__checkm2__bins"),
        mem_mb=esc("mem_mb", "assemble__checkm2__bins"),
        cpus_per_task=esc("cpus", "assemble__checkm2__bins"),
        slurm_partition=esc("partition", "assemble__checkm2__bins"),
        gres=lambda wc, attempt: f"{get_resources(wc, attempt, 'assemble__checkm2__bins')['nvme']}",
        attempt=esc("attempt", "assemble__checkm2__bins"),
    shell:
        """
        try_log={log}.try{resources.attempt}
        exec > "$try_log" 2>&1
        workdir={DREP}/checkm2_bins
        debug "threads={threads} bins={input.bins} reference_data={input.reference_data} workdir=$workdir"
        rm -rf "$workdir"

        # Without any bin, assemble__drep__run says why
        if [ -z "$(find {input.bins} -name '*.fa' -print -quit)" ]; then
            echo "No bin to judge"
            echo "genome,completeness,contamination" > {output}
            mv "$try_log" {log}
            exit 0
        fi

        checkm2 predict -i {input.bins} -x .fa -o "$workdir" -t {threads} \
            --database_path {input.reference_data} --remove_intermediates

        # dRep wants the name of each genome's file, and CheckM2 leaves out the .fa
        awk -F '\\t' -v OFS=, '
            NR == 1 {{
                for (i = 1; i <= NF; i++) column[$i] = i
                if (!("Name" in column && "Completeness" in column && "Contamination" in column)) {{
                    print "CheckM2 wrote no Name, Completeness or Contamination in its table" > "/dev/stderr"
                    exit 1
                }}
                print "genome", "completeness", "contamination"
                next
            }}
            {{ print $column["Name"] ".fa", $column["Completeness"], $column["Contamination"] }}
        ' "$workdir/quality_report.tsv" > {output}
        rm -rf "$workdir"
        mv "$try_log" {log}
        """


rule assemble__checkm2:
    """Judge every bin with CheckM2, the way dRep takes it with assemble: drep: quality: checkm2"""
    input:
        rules.assemble__checkm2__bins.output,


rule assemble__drep__run:
    """Dereplicate the bins of all assemblies into one set of genomes with dRep

    With assemble: drep: quality: checkm2 in the params file, dRep gets the numbers of assemble__checkm2__bins as
    --genomeInfo (in params.settings[extra]) and runs no CheckM 1. Then the table is the second input, which find skips
    as it looks for *.fa.
    """
    input:
        _BIN_FILES,
        drep_quality_table(params["assemble"]["drep"], BIN_QUALITY),
    output:
        genomes=directory(MAG_GENOMES),
        archives=expand(DREP / "{section}.tar.gz", section=("data", "data_tables")),
    log:
        DREP / "drep.log",
    benchmark:
        DREP / "benchmark/drep_run.tsv"
    container:
        docker["assemble"]
    threads: esc("cpus", "assemble__drep__run")
    resources:
        runtime=esc("runtime", "assemble__drep__run"),
        mem_mb=esc("mem_mb", "assemble__drep__run"),
        cpus_per_task=esc("cpus", "assemble__drep__run"),
        slurm_partition=esc("partition", "assemble__drep__run"),
        gres=lambda wc, attempt: f"{get_resources(wc, attempt, 'assemble__drep__run')['nvme']}",
        attempt=esc("attempt", "assemble__drep__run"),
    params:
        settings=drep_settings(params["assemble"]["drep"], BIN_QUALITY),
        compression=COMPRESSION,
    shell:
        """
        try_log={log}.try{resources.attempt}
        exec > "$try_log" 2>&1
        debug "threads={threads} settings={params.settings}"

        # Assemblies without bins are fine, but without any bin there is nothing to dereplicate
        if [ -z "$(find {input} -name '*.fa' -print -quit)" ]; then
            echo "No assembly has a bin after MAGScoT, so there is no MAG catalogue, and quantify and mag_annotate can't"
            echo "run. The logs of the binners and of MAGScoT in results/assemble say why. read_annotate, contig_annotate"
            echo "and eukaryote don't need MAGs, so you can still run them on their own."
            exit 1
        fi

        # dRep will not start over in a folder holding the results of a failed attempt
        rm -rf {DREP}/{{data,data_tables,dereplicated_genomes,figures,log}}

        # The genomes as a list in a file, as tens of thousands of names are too long for one command line
        find {input} -name '*.fa' | sort > {DREP}/genomes.txt
        debug "genomes=$(wc -l < {DREP}/genomes.txt)"

        dRep dereplicate {DREP} -g {DREP}/genomes.txt -p {threads} \
            -comp {params.settings[completeness]} -con {params.settings[contamination]} \
            -pa {params.settings[P_ani]} -sa {params.settings[S_ani]} -nc {params.settings[nc]} \
            {params.settings[extra]}

        # dRep can report that CheckM failed, still exit with 0, and leave no genomes
        if [ -z "$(find {output.genomes} -type f -name '*.fa*' -print -quit 2>/dev/null)" ]; then
            echo "dRep wrote no genomes. Its messages are above, and {DREP}/log/logger.log has the details."
            exit 1
        fi

        for section in data data_tables; do
            tar -C {DREP} -cv -I "pigz -{params.compression} -p {threads}" --remove-files -f {DREP}/$section.tar.gz $section
        done

        find {output.genomes} -type f -not -name "*.gz" -exec pigz -{params.compression} -p {threads} {{}} +

        mv "$try_log" {log}
        """


rule assemble__drep__catalogue:
    """Concatenate the dereplicated genomes into the MAG catalogue"""
    input:
        MAG_GENOMES,
    output:
        MAG_CATALOGUE,
    log:
        DREP / "dereplicated_genomes.log",
    benchmark:
        DREP / "benchmark/join_genomes.tsv"
    container:
        docker["assemble"]
    params:
        compression=COMPRESSION,
    threads: esc("cpus", "assemble__drep__catalogue")
    resources:
        runtime=esc("runtime", "assemble__drep__catalogue"),
        mem_mb=esc("mem_mb", "assemble__drep__catalogue"),
        cpus_per_task=esc("cpus", "assemble__drep__catalogue"),
        slurm_partition=esc("partition", "assemble__drep__catalogue"),
        gres=lambda wc, attempt: f"{get_resources(wc, attempt, 'assemble__drep__catalogue')['nvme']}",
        attempt=esc("attempt", "assemble__drep__catalogue"),
    shell:
        """
        exec 2> {log}
        debug "genomes={input} threads={threads} catalogue={output}"
        find {input} -name '*.fa.gz' | sort | xargs zcat | bgzip -l {params.compression} -@ {threads} > {output}
        """


rule assemble__drep:
    """Build the MAG catalogue from the bins of all assemblies"""
    input:
        MAG_CATALOGUE,
