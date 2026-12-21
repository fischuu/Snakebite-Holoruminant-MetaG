rule mag_annotate__bakta__run:
    """Annotate the MAG catalogue with Bakta: all dereplicated genomes as one FASTA

    Bakta learns what a gene looks like from all contigs it gets, so here from a mixture of species. With --meta in
    mag_annotate: bakta: additional_options of the params file it uses its model for metagenomes instead.

    Bakta always keeps a log of its own, bakta.log, next to its results. Two programs that write the same file
    overwrite each other, so the log of this rule, with what Bakta prints, has another name.
    """
    input:
        contigs=MAG_CATALOGUE,
    output:
        tsv=BAKTA / "bakta.tsv",
        faa=BAKTA / "bakta.faa",
    log:
        BAKTA / "bakta.run.log",
    benchmark:
        BAKTA / "benchmark.tsv"
    container:
        docker["mag_annotate"]
    params:
        out_dir=BAKTA,
        db=features["databases"]["bakta"],
        options=params["mag_annotate"]["bakta"]["additional_options"],
    threads: esc("cpus", "mag_annotate__bakta__run")
    resources:
        runtime=esc("runtime", "mag_annotate__bakta__run"),
        mem_mb=esc("mem_mb", "mag_annotate__bakta__run"),
        cpus_per_task=esc("cpus", "mag_annotate__bakta__run"),
        slurm_partition=esc("partition", "mag_annotate__bakta__run"),
        gres=lambda wc, attempt: f"{get_resources(wc, attempt, 'mag_annotate__bakta__run')['nvme']}",
        attempt=esc("attempt", "mag_annotate__bakta__run"),
    shell:
        """
        exec > {log} 2>&1
        debug "db={params.db} out_dir={params.out_dir} threads={threads} contigs={input.contigs} options={params.options}"

        # Bakta starts tRNAscan-SE, which looks up $TMPDIR itself. On a cluster that can be a folder of the SLURM job
        # that the container doesn't see, so it gets a folder of this job's own, which is removed however the job
        # ends (job_tmp is a function of shell.prefix in the Snakefile).
        job_tmp tmp_dir "/tmp/bakta.XXXXXX"
        export TMPDIR="$tmp_dir"

        bakta --db {params.db} \
              --force \
              --verbose \
              --output {params.out_dir} \
              --prefix bakta \
              --threads {threads} \
              {params.options} \
              {input.contigs}
        """


rule mag_annotate__bakta_mags__run:
    """Run Bakta over the binned contigs of one assembly, so the bins before dereplication

    An assembly can have no bin after MAGScoT, and Bakta stops with an error when it gets no contigs. That's no reason
    to stop the pipeline, so the rule then writes a table with only a header, and an empty protein file.

    Bakta's own log is bakta_<assembly>.log, so the log of this rule has another name, see mag_annotate__bakta__run.
    """
    input:
        contigs=MAGSCOT / "{assembly_id}.fa.gz",
    output:
        tsv=BAKTAMAG / "bakta_{assembly_id}.tsv",
        faa=BAKTAMAG / "bakta_{assembly_id}.faa",
    log:
        BAKTAMAG / "bakta_{assembly_id}.run.log",
    benchmark:
        BAKTAMAG / "benchmark_{assembly_id}.tsv"
    container:
        docker["mag_annotate"]
    params:
        out_dir=BAKTAMAG,
        db=features["databases"]["bakta"],
        options=params["mag_annotate"]["bakta"]["additional_options"],
    threads: esc("cpus", "mag_annotate__bakta_mags__run")
    resources:
        runtime=esc("runtime", "mag_annotate__bakta_mags__run"),
        mem_mb=esc("mem_mb", "mag_annotate__bakta_mags__run"),
        cpus_per_task=esc("cpus", "mag_annotate__bakta_mags__run"),
        slurm_partition=esc("partition", "mag_annotate__bakta_mags__run"),
        gres=lambda wc, attempt: f"{get_resources(wc, attempt, 'mag_annotate__bakta_mags__run')['nvme']}",
        attempt=esc("attempt", "mag_annotate__bakta_mags__run"),
    shell:
        """
        exec > {log} 2>&1
        debug "assembly_id={wildcards.assembly_id} db={params.db} out_dir={params.out_dir} threads={threads} options={params.options}"

        n_contigs=$(zcat {input.contigs} | awk '/^>/ {{ n++ }} END {{ print n + 0 }}')
        if [ "$n_contigs" -eq 0 ]; then
            echo "WARNING: this assembly has no bins, so {input.contigs} is empty and Bakta has nothing to annotate"
            printf '#Sequence Id\tType\tStart\tStop\tStrand\tLocus Tag\tGene\tProduct\tDbXrefs\n' > {output.tsv}
            : > {output.faa}
            exit 0
        fi

        # A folder of this job's own for tRNAscan-SE, see mag_annotate__bakta__run
        job_tmp tmp_dir "/tmp/bakta_mags.{wildcards.assembly_id}.XXXXXX"
        export TMPDIR="$tmp_dir"

        bakta --db {params.db} \
              --force \
              --verbose \
              --output {params.out_dir} \
              --prefix bakta_{wildcards.assembly_id} \
              --threads {threads} \
              {params.options} \
              {input.contigs}
        """


rule mag_annotate__bakta_mags:
    """Run Bakta over the binned contigs of every assembly"""
    input:
        expand(BAKTAMAG / "bakta_{assembly_id}.faa", assembly_id=ASSEMBLIES),


rule mag_annotate__bakta:
    """Annotate the MAG catalogue with Bakta"""
    input:
        rules.mag_annotate__bakta__run.output,
