rule contig_annotate__ncyc__prepare_input:
    """Count the proteins of every assembly, as NCycProfiler wants a table with the number of sequences of each file"""
    input:
        [
            CONTIG_PRODIGAL / f"{assembly_id}/{assembly_id}.prodigal.fa"
            for assembly_id in ASSEMBLIES
        ],
    output:
        CONTIG_NCYC / "ncyc_samples.tsv",
    log:
        CONTIG_NCYC / "log" / "ncyc_samples.log",
    benchmark:
        CONTIG_NCYC / "benchmark" / "ncyc_samples.tsv"
    container:
        docker["mag_annotate"]
    threads: esc("cpus", "contig_annotate__ncyc__prepare_input")
    resources:
        runtime=esc("runtime", "contig_annotate__ncyc__prepare_input"),
        mem_mb=esc("mem_mb", "contig_annotate__ncyc__prepare_input"),
        cpus_per_task=esc("cpus", "contig_annotate__ncyc__prepare_input"),
        slurm_partition=esc("partition", "contig_annotate__ncyc__prepare_input"),
        gres=lambda wc, attempt: f"{get_resources(wc, attempt, 'contig_annotate__ncyc__prepare_input')['nvme']}",
        attempt=esc("attempt", "contig_annotate__ncyc__prepare_input"),
    params:
        script_folder=SCRIPT_FOLDER,
    shell:
        """
        exec > {log} 2>&1
        debug "files=$(echo {input} | wc -w) output={output}"
        bash {params.script_folder}/prepare_ncyc_inputs.sh {output} fa {input}
        """


rule contig_annotate__ncyc__run:
    """Genes of the nitrogen cycle among the proteins of all assemblies (NCycProfiler with DIAMOND)

    NCycProfiler takes every file of a folder and writes DIAMOND's hits next to them first. So it gets a folder of this
    job's own with links to the listed files, as for the reads (read_annotate__ncyc__run).
    """
    input:
        samples=CONTIG_NCYC / "ncyc_samples.tsv",
        proteins=[
            CONTIG_PRODIGAL / f"{assembly_id}/{assembly_id}.prodigal.fa"
            for assembly_id in ASSEMBLIES
        ],
    output:
        CONTIG_NCYC / "ncyc_results.tsv",
    log:
        CONTIG_NCYC / "log" / "ncyc_run.log",
    benchmark:
        CONTIG_NCYC / "benchmark" / "ncyc_run.tsv"
    container:
        docker["mag_annotate"]
    threads: esc("cpus", "contig_annotate__ncyc__run")
    resources:
        runtime=esc("runtime", "contig_annotate__ncyc__run"),
        mem_mb=esc("mem_mb", "contig_annotate__ncyc__run"),
        cpus_per_task=esc("cpus", "contig_annotate__ncyc__run"),
        slurm_partition=esc("partition", "contig_annotate__ncyc__run"),
        gres=lambda wc, attempt: f"{get_resources(wc, attempt, 'contig_annotate__ncyc__run')['nvme']}",
        attempt=esc("attempt", "contig_annotate__ncyc__run"),
    params:
        script_folder=SCRIPT_FOLDER,
        outdir=CONTIG_NCYC,
        faa=features["databases"]["ncyc"],
    shell:
        """
        exec > {log} 2>&1

        # The other files of the database are expected next to the .faa
        db_folder=$(dirname {params.faa})
        debug "threads={threads} db_faa={params.faa} db_folder=$db_folder outdir={params.outdir}"

        # job_tmp is a function of shell.prefix in the Snakefile: a folder of this job's own, removed however the job ends
        job_tmp links {params.outdir}/proteins.XXXXXX
        for proteins in {input.proteins}; do
            ln -s "$(realpath "$proteins")" "$links/"
        done

        perl {params.script_folder}/NCycProfiler.PL \
                            -d "$links" \
                            -db_faa {params.faa} \
                            -db_folder "$db_folder" \
                            -m diamond -f fa -s prot \
                            -si {input.samples} \
                            -of {params.outdir} \
                            -o {output}
        """


rule contig_annotate__ncyc:
    """Find the genes of the nitrogen cycle among the proteins of all assemblies (not part of contig_annotate, see contig_annotate_extra)"""
    input:
        rules.contig_annotate__ncyc__run.output,
