rule assemble__megahit__run:
    """Assemble the libraries of one assembly_id with MEGAHIT and give the contigs pipeline ids

    A failed attempt leaves MEGAHIT's folder behind. With --continue, the next attempt goes on from the last checkpoint
    in it, which saves days after a time limit. MEGAHIT then takes all options from that earlier attempt, also its
    memory and threads, so the folder is kept only if the reads and the settings are still the same. Without a
    checkpoint, MEGAHIT starts new, and needs --force to write into the folder that is there already.

    --memory: without it, MEGAHIT plans with 90% of the memory of the node, whatever the job got.
    """
    input:
        forwards=assembly_reads(1),
        reverses=assembly_reads(2),
    output:
        contigs=MEGAHIT / "{assembly_id}.fa.gz",
        workdir_archive=MEGAHIT / "{assembly_id}.tar.gz",
    log:
        MEGAHIT / "{assembly_id}.log",
    benchmark:
        MEGAHIT / "benchmark/{assembly_id}.tsv"
    container:
        docker["assemble"]
    threads: esc("cpus", "assemble__megahit__run")
    resources:
        runtime=esc("runtime", "assemble__megahit__run"),
        mem_mb=esc("mem_mb", "assemble__megahit__run"),
        cpus_per_task=esc("cpus", "assemble__megahit__run"),
        slurm_partition=esc("partition", "assemble__megahit__run"),
        gres=lambda wc, attempt: f"{get_resources(wc, attempt, 'assemble__megahit__run')['nvme']}",
        attempt=esc("attempt", "assemble__megahit__run"),
    params:
        workdir=lambda w: MEGAHIT / w.assembly_id,
        forwards=assembly_reads(1, separator=","),
        reverses=assembly_reads(2, separator=","),
        settings=params["assemble"]["megahit"],
        script_folder=SCRIPT_FOLDER,
        compression=COMPRESSION,
    shell:
        """
        try_log={log}.try{resources.attempt}
        exec > "$try_log" 2>&1
        debug "assembly_id={wildcards.assembly_id} threads={threads} mem_mb={resources.mem_mb} settings={params.settings}"

        asked="reads: {params.forwards} {params.reverses}; settings: {params.settings}"
        if [ -d {params.workdir} ] && [ "$(cat {params.workdir}/asked.txt 2> /dev/null)" != "$asked" ]; then
            echo "The folder of an earlier attempt is for other reads or settings, so it is removed"
            rm -rf {params.workdir}
        fi
        mkdir -p {params.workdir}
        echo "$asked" > {params.workdir}/asked.txt

        # In bytes: 90% of what the job has, as the graph isn't all that MEGAHIT keeps in memory
        megahit -1 {params.forwards} -2 {params.reverses} -o {params.workdir} -t {threads} \
            --memory $(({resources.mem_mb} * 900000)) \
            --min-count {params.settings[mincount]} \
            --k-min {params.settings[kmin]} --k-max {params.settings[kmax]} --k-step {params.settings[kstep]} \
            --min-contig-len {params.settings[min_contig_len]} \
            --force --continue --verbose {params.settings[additional_options]}

        python {params.script_folder}/contig_ids.py {wildcards.assembly_id} {params.workdir}/final.contigs.fa \
            | bgzip -l {params.compression} -@ {threads} > {output.contigs}

        tar -cv -I "pigz -{params.compression} -p {threads}" --remove-files -f {output.workdir_archive} {params.workdir}

        mv "$try_log" {log}
        """


rule assemble__megahit:
    """Run MEGAHIT for every assembly"""
    input:
        expand(MEGAHIT / "{assembly_id}.fa.gz", assembly_id=ASSEMBLIES),
