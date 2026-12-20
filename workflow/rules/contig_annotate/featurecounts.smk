if params["assemble"]["samtools"]["out_type"].upper() == "CRAM":

    rule contig_annotate__cram_to_bam:
        """The alignment of one library as BAM, as featureCounts doesn't read CRAM. Removed when featureCounts is done"""
        input:
            ASSEMBLY_MAPPING / "{assembly_id}.{sample_id}.{library_id}.cram",
        output:
            temp(ASSEMBLY_MAPPING / "{assembly_id}.{sample_id}.{library_id}.bam"),
        log:
            log=ASSEMBLY_MAPPING
            / "{assembly_id}.{sample_id}.{library_id}.cramToBam.log",
        benchmark:
            ASSEMBLY_MAPPING / "benchmark/{assembly_id}.{sample_id}.{library_id}.cramToBam.tsv"
        container:
            docker["assemble"]
        threads: esc("cpus", "contig_annotate__cram_to_bam")
        resources:
            runtime=esc("runtime", "contig_annotate__cram_to_bam"),
            mem_mb=esc("mem_mb", "contig_annotate__cram_to_bam"),
            cpus_per_task=esc("cpus", "contig_annotate__cram_to_bam"),
            slurm_partition=esc("partition", "contig_annotate__cram_to_bam"),
            gres=lambda wc, attempt: f"{get_resources(wc, attempt, 'contig_annotate__cram_to_bam')['nvme']}",
            attempt=esc("attempt", "contig_annotate__cram_to_bam"),
        shell:
            """
            exec > {log} 2>&1
            debug "assembly_id={wildcards.assembly_id} sample={wildcards.sample_id} library={wildcards.library_id} threads={threads} input={input} output={output}"
            echo "[{wildcards.assembly_id}] converting {wildcards.sample_id}.{wildcards.library_id} CRAM to BAM"
            samtools view -b -1 -@ {threads} -o {output} {input}
            echo "done"
            """


rule contig_annotate__featurecounts__run:
    """Count the read pairs of one library in the genes that Prodigal predicted on its assembly (featureCounts)

    -p counts read pairs in the version of the image, 2.0.1. From 2.0.2 on, featureCounts wants --countReadPairs for
    that, and -p alone counts single reads. So the options change together with the image.
    """
    input:
        bam=ASSEMBLY_MAPPING / "{assembly_id}.{sample_id}.{library_id}.bam",
        gtf=CONTIG_PRODIGAL / "{assembly_id}/{assembly_id}.prodigal.gtf",
    output:
        file=CONTIG_FEATURECOUNTS
        / "{assembly_id}/{assembly_id}_{sample_id}.{library_id}.prodigal_fc.txt",
    log:
        CONTIG_FEATURECOUNTS
        / "{assembly_id}/{assembly_id}_{sample_id}.{library_id}.prodigal_fc.log",
    benchmark:
        CONTIG_FEATURECOUNTS
        / "benchmark/{assembly_id}_{sample_id}.{library_id}.tsv"
    threads: esc("cpus", "contig_annotate__featurecounts__run")
    resources:
        runtime=esc("runtime", "contig_annotate__featurecounts__run"),
        mem_mb=esc("mem_mb", "contig_annotate__featurecounts__run"),
        cpus_per_task=esc("cpus", "contig_annotate__featurecounts__run"),
        slurm_partition=esc("partition", "contig_annotate__featurecounts__run"),
        gres=lambda wc, attempt: f"{get_resources(wc, attempt, 'contig_annotate__featurecounts__run')['nvme']}",
        attempt=esc("attempt", "contig_annotate__featurecounts__run"),
    container:
        docker["subread"]
    shell:
        """
        exec > {log} 2>&1
        debug "assembly_id={wildcards.assembly_id} sample={wildcards.sample_id} library={wildcards.library_id} threads={threads} bam={input.bam} gtf={input.gtf} output={output.file}"

        # Its temporary files go into a folder of this job's own, which is removed however the job ends (job_tmp is
        # a function of shell.prefix in the Snakefile). Otherwise a failed attempt leaves them next to the counts.
        job_tmp work "$(dirname {output.file})/{wildcards.sample_id}.{wildcards.library_id}.work.XXXXXX"

        featureCounts -p \
                      -T {threads} \
                      -F GFF3 \
                      -a {input.gtf} \
                      -o {output.file} \
                      -t CDS \
                      -g ID \
                      --tmpDir "$work" \
                      {input.bam}
        """


rule contig_annotate__featurecounts:
    """Count the reads of every library in the genes of every assembly it belongs to"""
    input:
        [
            CONTIG_FEATURECOUNTS
            / f"{assembly_id}/{assembly_id}_{sample_id}.{library_id}.prodigal_fc.txt"
            for assembly_id, sample_id, library_id in ASSEMBLY_LIBRARIES
        ],
