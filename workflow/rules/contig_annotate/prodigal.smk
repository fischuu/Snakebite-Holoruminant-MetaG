rule contig_annotate__prodigal__run:
    """Predict the genes of one assembly with Prodigal: proteins, and their places as GFF, with and without comments

    MAGScoT predicts the same genes for itself (assemble__magscot__prodigal), on pieces of the assembly in parallel.
    """
    input:
        assembly=CONTIGS,
    output:
        fa=CONTIG_PRODIGAL / "{assembly_id}/{assembly_id}.prodigal.fa",
        gtf=CONTIG_PRODIGAL / "{assembly_id}/{assembly_id}.prodigal.gtf",
        gtfplain=CONTIG_PRODIGAL / "{assembly_id}/{assembly_id}.prodigal_plain.gtf",
    log:
        CONTIG_PRODIGAL / "{assembly_id}/{assembly_id}.log",
    benchmark:
        CONTIG_PRODIGAL / "benchmark/{assembly_id}.tsv"
    container:
        docker["assemble"]
    threads: esc("cpus", "contig_annotate__prodigal__run")
    resources:
        runtime=esc("runtime", "contig_annotate__prodigal__run"),
        mem_mb=esc("mem_mb", "contig_annotate__prodigal__run"),
        cpus_per_task=esc("cpus", "contig_annotate__prodigal__run"),
        slurm_partition=esc("partition", "contig_annotate__prodigal__run"),
        gres=lambda wc, attempt: f"{get_resources(wc, attempt, 'contig_annotate__prodigal__run')['nvme']}",
        attempt=esc("attempt", "contig_annotate__prodigal__run"),
    shell:
        """
         exec 2> {log}
         debug "assembly_id={wildcards.assembly_id} threads={threads} assembly_input={input.assembly} out_fa={output.fa} out_gtf={output.gtf}"
         prodigal -i <(gunzip -c {input.assembly}) \
                  -o {output.gtf} \
                  -a {output.fa} \
                  -p meta -f gff

         grep -v '^#' {output.gtf} > {output.gtfplain}
    """


checkpoint contig_annotate__prodigal__cut:
    """Cut the proteins of one assembly into files of contig_annotate: prodigal: split proteins each, for eggNOG-mapper

    How many files there are is only known when this has run, so it is a checkpoint, and the jobs of eggNOG-mapper
    appear after it.
    """
    input:
        fa=CONTIG_PRODIGAL / "{assembly_id}/{assembly_id}.prodigal.fa",
    output:
        directory(CONTIG_PRODIGAL / "{assembly_id}/Chunks/"),
    params:
        out=lambda wildcards: CONTIG_PRODIGAL
        / f"{wildcards.assembly_id}/Chunks/prodigal.chunk",
        script_folder=SCRIPT_FOLDER,
        split=params["contig_annotate"]["prodigal"]["split"],
    log:
        CONTIG_PRODIGAL / "logs/{assembly_id}_cut_prodigal.log",
    benchmark:
        CONTIG_PRODIGAL / "benchmark/{assembly_id}_cut_prodigal.tsv"
    threads: esc("cpus", "contig_annotate__prodigal__cut")
    resources:
        runtime=esc("runtime", "contig_annotate__prodigal__cut"),
        mem_mb=esc("mem_mb", "contig_annotate__prodigal__cut"),
        cpus_per_task=esc("cpus", "contig_annotate__prodigal__cut"),
        slurm_partition=esc("partition", "contig_annotate__prodigal__cut"),
        gres=lambda wc, attempt: f"{get_resources(wc, attempt, 'contig_annotate__prodigal__cut')['nvme']}",
        attempt=esc("attempt", "contig_annotate__prodigal__cut"),
    container:
        docker["mag_annotate"]
    shell:
        """
        exec > {log} 2>&1
        debug "assembly_id={wildcards.assembly_id} threads={threads} split={params.split} input={input}"
        mkdir -p {output}
        bash {params.script_folder}/cutProdigal.sh {params.split} {params.out} {input}
        """


rule contig_annotate__prodigal:
    """Run prodigal on all assemblies"""
    input:
        expand(
            CONTIG_PRODIGAL / "{assembly_id}/{assembly_id}.prodigal.fa",
            assembly_id=ASSEMBLIES,
        ),
