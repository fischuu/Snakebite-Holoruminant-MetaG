rule mag_annotate__summary__table:
    """One table with a line per MAG: where it is from, size, quality, taxonomy, rRNA and tRNA genes

    The facts are from the genomes themselves, CheckM2, GTDB-Tk and DRAM, which each write the name of a genome in
    their own way. workflow/scripts/mag_summary.py describes the columns.
    """
    input:
        genomes=MAG_GENOMES,
        checkm2=CHECKM2 / "quality_report.tsv",
        gtdbtk=GTDBTK / "gtdbtk.summary.tsv",
        dram=DRAM / "genome_stats.tsv",
    output:
        MAG_SUMMARY / "mags.tsv",
    log:
        MAG_SUMMARY / "mags.log",
    benchmark:
        MAG_SUMMARY / "benchmark.tsv"
    container:
        docker["assemble"]
    params:
        script_folder=SCRIPT_FOLDER,
    threads: esc("cpus", "mag_annotate__summary__table")
    resources:
        runtime=esc("runtime", "mag_annotate__summary__table"),
        mem_mb=esc("mem_mb", "mag_annotate__summary__table"),
        cpus_per_task=esc("cpus", "mag_annotate__summary__table"),
        slurm_partition=esc("partition", "mag_annotate__summary__table"),
        gres=lambda wc, attempt: f"{get_resources(wc, attempt, 'mag_annotate__summary__table')['nvme']}",
        attempt=esc("attempt", "mag_annotate__summary__table"),
    shell:
        """
        exec 2> {log}
        debug "genomes={input.genomes} checkm2={input.checkm2} gtdbtk={input.gtdbtk} dram={input.dram}"
        python {params.script_folder}/mag_summary.py {input.genomes} {input.checkm2} {input.gtdbtk} {input.dram} > {output}
        """


rule mag_annotate__summary:
    """The table of all MAGs"""
    input:
        rules.mag_annotate__summary__table.output,
