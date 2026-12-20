rule assemble__metabat2__run:
    """Bin the contigs of one assembly with MetaBAT2, using each contig's depth in each library"""
    input:
        contigs=CONTIGS,
        bams=assembly_bams,
        # MetaBAT2 doesn't read these. They are asked for here so that every alignment keeps its index, as before
        indexes=assembly_alignment_indexes,
    output:
        directory(METABAT2 / "{assembly_id}"),
    log:
        METABAT2 / "{assembly_id}.log",
    benchmark:
        METABAT2 / "benchmark/{assembly_id}.tsv"
    container:
        docker["assemble"]
    params:
        min_contig=params["assemble"]["metabat"]["min_contig_len"],
        compression=COMPRESSION,
    threads: esc("cpus", "assemble__metabat2__run")
    resources:
        runtime=esc("runtime", "assemble__metabat2__run"),
        mem_mb=esc("mem_mb", "assemble__metabat2__run"),
        cpus_per_task=esc("cpus", "assemble__metabat2__run"),
        slurm_partition=esc("partition", "assemble__metabat2__run"),
        gres=lambda wc, attempt: f"{get_resources(wc, attempt, 'assemble__metabat2__run')['nvme']}",
        attempt=esc("attempt", "assemble__metabat2__run"),
    shell:
        """
        exec > {log} 2>&1
        debug "assembly_id={wildcards.assembly_id} threads={threads} min_contig={params.min_contig}"

        # The depth of the contigs, in a folder of this job's own, which is removed however the job ends (job_tmp is a
        # function of shell.prefix in the Snakefile). The BAMs get the names there that they had when this rule made
        # them itself, as the names are the column names of the depth table
        job_tmp work {METABAT2}/{wildcards.assembly_id}.work.XXXXXX
        bams=()
        for mapped in {input.bams}; do
            bam="$work/$(basename "${{mapped%.mapped.bam}}").bam"
            ln -s "$(realpath "$mapped")" "$bam"
            bams+=("$bam")
        done

        jgi_summarize_bam_contig_depths --outputDepth "$work/depth" --pairedContigs "$work/paired" "${{bams[@]}}"

        metabat2 -i {input.contigs} -a "$work/depth" -o {output}/bin \
            -m {params.min_contig} -t {threads} -v

        find {output} -name "*.fa" -exec pigz -{params.compression} {{}} +

        # A small or poor assembly can leave MetaBAT2 without bins. That's no error for MetaBAT2 either.
        if [ -z "$(find {output} -name '*.fa.gz' -print -quit)" ]; then
            echo "WARNING: MetaBAT2 formed no bins for this assembly"
        fi
        """


rule assemble__metabat2:
    """Run MetaBAT2 for every assembly"""
    input:
        expand(METABAT2 / "{assembly_id}", assembly_id=ASSEMBLIES),
