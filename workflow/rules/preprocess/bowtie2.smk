rule preprocess__bowtie2__build:
    """Index one host genome for read mapping"""
    input:
        genome=HOST_FASTA,
        fai=HOST_FAI,
    output:
        index=touch(HOST_INDEX / "{genome}"),
    log:
        HOST_INDEX / "{genome}.log",
    benchmark:
        HOST_INDEX / "benchmark/{genome}.tsv"
    container:
        docker["bowtie2"]
    threads: esc("cpus", "preprocess__bowtie2__build")
    resources:
        runtime=esc("runtime", "preprocess__bowtie2__build"),
        mem_mb=esc("mem_mb", "preprocess__bowtie2__build"),
        cpus_per_task=esc("cpus", "preprocess__bowtie2__build"),
        slurm_partition=esc("partition", "preprocess__bowtie2__build"),
        gres=lambda wc, attempt: f"{get_resources(wc, attempt, 'preprocess__bowtie2__build')['nvme']}",
        attempt=esc("attempt", "preprocess__bowtie2__build"),
    shell:
        """
        try_log={log}.try{resources.attempt}
        exec > "$try_log" 2>&1
        debug "genome={wildcards.genome} threads={threads}"
        bowtie2-build --threads {threads} {input.genome} {output.index}
        mv "$try_log" {log}
        """


rule preprocess__bowtie2__map:
    """Map one library against one host genome, as one step of the decontamination chain, and keep the pairs without host

    One stream, without a file of the alignments: bowtie2 writes every line to the statistics and the counts per sequence
    of the host, and to samtools fastq, which keeps the pairs with neither mate on this host (-f 12) for the next step of
    the chain. bowtie2 writes the two mates of a pair one after the other, so they need no sort by name, and --reorder
    keeps the order of the input, whatever the number of threads. Before 0.9, a sorted CRAM was written first, and the
    statistics, the counts and the reads were made from it in jobs of their own: the reads and numbers are the same, see
    the CHANGELOG.
    """
    input:
        forward_=reads_for_host_mapping(1),
        reverse_=reads_for_host_mapping(2),
        index=HOST_INDEX / "{genome}",
        genome=HOST_FASTA,
        fai=HOST_FAI,
    output:
        forward_=temp(HOST_MAPPING / "non{genome}" / f"{LIBRARY}_1.fq.gz"),
        reverse_=temp(HOST_MAPPING / "non{genome}" / f"{LIBRARY}_2.fq.gz"),
        counts=HOST_COUNTS / "{genome}" / f"{LIBRARY}.chr_alignment_counts.tsv",
        stats=HOST_MAPPING / "{genome}" / f"{LIBRARY}.stats.txt",
        flagstats=HOST_MAPPING / "{genome}" / f"{LIBRARY}.flagstats.txt",
    log:
        HOST_MAPPING / "{genome}" / f"{LIBRARY}.log",
    benchmark:
        HOST_MAPPING / "benchmark/{genome}" / f"{LIBRARY}.tsv"
    params:
        rg_id=compose_rg_id,
        rg_extra=compose_rg_extra,
        compression=COMPRESSION,
    container:
        docker["bowtie2"]
    threads: esc("cpus", "preprocess__bowtie2__map")
    resources:
        runtime=esc("runtime", "preprocess__bowtie2__map"),
        mem_mb=esc("mem_mb", "preprocess__bowtie2__map"),
        cpus_per_task=esc("cpus", "preprocess__bowtie2__map"),
        slurm_partition=esc("partition", "preprocess__bowtie2__map"),
        gres=lambda wc, attempt: f"{get_resources(wc, attempt, 'preprocess__bowtie2__map')['nvme']}",
        attempt=esc("attempt", "preprocess__bowtie2__map"),
    shell:
        """
        try_log={log}.try{resources.attempt}
        exec > "$try_log" 2>&1
        debug "library={wildcards.sample_id}.{wildcards.library_id} genome={wildcards.genome} threads={threads}"
        debug "forward={input.forward_} reverse={input.reverse_} non_host={output.forward_}"

        # The named pipes to the statistics and the counts, in a folder of this job's own that is removed however the job
        # ends (job_tmp is a function of shell.prefix in the Snakefile)
        job_tmp pipes "$(dirname {output.forward_})/{wildcards.sample_id}.{wildcards.library_id}.pipes.XXXXXX"
        mkfifo "$pipes/stats" "$pipes/flagstats" "$pipes/counts"
        samtools stats --reference {input.genome} - < "$pipes/stats" > {output.stats} &
        stats=$!
        samtools flagstats - < "$pipes/flagstats" > {output.flagstats} &
        flagstats=$!
        # Mapped reads per sequence of the host as samtools idxstats counts them, all lines without flag 4, and the line
        # "* 0" at the end, as idxstats has it
        awk -F '\\t' '
            /^@SQ/ {{
                for (i = 2; i <= NF; i++) if ($i ~ /^SN:/) {{ name = substr($i, 4); order[++n] = name; mapped[name] = 0 }}
                next
            }}
            /^@/ {{ next }}
            int($2 / 4) % 2 == 0 {{ mapped[$3]++ }}
            END {{ for (i = 1; i <= n; i++) print order[i], mapped[order[i]]; print "*", 0 }}
        ' < "$pipes/counts" > {output.counts} &
        counts=$!

        bowtie2 --threads {threads} --reorder --rg-id '{params.rg_id}' --rg '{params.rg_extra}' \
                -x {input.index} -1 {input.forward_} -2 {input.reverse_} \
            | tee "$pipes/stats" "$pipes/flagstats" "$pipes/counts" \
            | samtools view -u -f 12 - \
            | samtools fastq -N -0 /dev/null -c {params.compression} -@ {threads} \
                -1 {output.forward_} \
                -2 {output.reverse_}

        # wait returns the status of each, so that a failure of the statistics fails the job
        wait "$stats"
        wait "$flagstats"
        wait "$counts"

        mv "$try_log" {log}
        """


# preprocess__bowtie2__map writes the flagstats of a host mapping itself. helpers__samtools__flagstats_cram could make the
# same file from a CRAM that a run before 0.9 left behind, and Snakemake would stop, as it couldn't choose
ruleorder: preprocess__bowtie2__map > helpers__samtools__flagstats_cram


rule preprocess__bowtie2__store_final:
    """Copy the fully preprocessed reads (after the last host, or after fastp without hosts) to their final place

    A copy and not a hard link, though a link would take no time and no space: after a job, Snakemake sets the time
    of its outputs to now, and with a link that is the time of the input too, as both are one file. Each rule that
    read the input before would then be older than its input, and run again at the next start (FastQC, and without
    hosts Kraken2). With both files in one job, the job itself fails for that reason ("Output ... has older
    modification time than input ...").
    """
    input:
        forward_=reads_after_last_host(1),
        reverse_=reads_after_last_host(2),
    output:
        forward_=CLEAN_FORWARD,
        reverse_=CLEAN_REVERSE,
    log:
        CLEAN_READS / "log" / f"{LIBRARY}.log",
    benchmark:
        CLEAN_READS / "benchmark" / f"{LIBRARY}.tsv"
    container:
        docker["bowtie2"]
    threads: esc("cpus", "preprocess__bowtie2__store_final")
    resources:
        runtime=esc("runtime", "preprocess__bowtie2__store_final"),
        mem_mb=esc("mem_mb", "preprocess__bowtie2__store_final"),
        cpus_per_task=esc("cpus", "preprocess__bowtie2__store_final"),
        slurm_partition=esc("partition", "preprocess__bowtie2__store_final"),
        gres=lambda wc, attempt: f"{get_resources(wc, attempt, 'preprocess__bowtie2__store_final')['nvme']}",
        attempt=esc("attempt", "preprocess__bowtie2__store_final"),
    shell:
        """
        exec > {log} 2>&1
        debug "library={wildcards.sample_id}.{wildcards.library_id} forward={input.forward_} reverse={input.reverse_}"
        cp {input.forward_} {output.forward_}
        cp {input.reverse_} {output.reverse_}
        """


rule preprocess__bowtie2__extract_nonhost:
    """Store the final decontaminated FASTQs for every sample/library"""
    input:
        [
            CLEAN_READS / f"{sample_id}.{library_id}_{end}.fq.gz"
            for sample_id, library_id in SAMPLE_LIBRARY
            for end in (1, 2)
        ],


rule preprocess__bowtie2:
    """Run the full host-decontamination chain (index, map and keep the pairs without host, store) for every host"""
    input:
        rules.preprocess__bowtie2__extract_nonhost.input,
