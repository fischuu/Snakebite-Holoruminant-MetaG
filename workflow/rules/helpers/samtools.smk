rule helpers__samtools__index_bam:
    """samtools index of a BAM"""
    input:
        "{prefix}.bam",
    output:
        "{prefix}.bam.bai",
    container:
        docker["helpers"]
    threads: esc("cpus", "helpers__samtools__index_bam")
    resources:
        runtime=esc("runtime", "helpers__samtools__index_bam"),
        mem_mb=esc("mem_mb", "helpers__samtools__index_bam"),
        cpus_per_task=esc("cpus", "helpers__samtools__index_bam"),
        slurm_partition=esc("partition", "helpers__samtools__index_bam"),
        gres=lambda wc, attempt: f"{get_resources(wc, attempt, 'helpers__samtools__index_bam')['nvme']}",
        attempt=esc("attempt", "helpers__samtools__index_bam"),
    log:
        "{prefix}.bam.bai.log",
    benchmark:
        "benchmark/{prefix}.bam.bai.tsv"
    shell:
        """
        exec > {log} 2>&1
        samtools index {input}
        """


rule helpers__samtools__index_cram:
    """samtools index of a CRAM"""
    input:
        "{prefix}.cram",
    output:
        "{prefix}.cram.crai",
    container:
        docker["helpers"]
    threads: esc("cpus", "helpers__samtools__index_cram")
    resources:
        runtime=esc("runtime", "helpers__samtools__index_cram"),
        mem_mb=esc("mem_mb", "helpers__samtools__index_cram"),
        cpus_per_task=esc("cpus", "helpers__samtools__index_cram"),
        slurm_partition=esc("partition", "helpers__samtools__index_cram"),
        gres=lambda wc, attempt: f"{get_resources(wc, attempt, 'helpers__samtools__index_cram')['nvme']}",
        attempt=esc("attempt", "helpers__samtools__index_cram"),
    log:
        "{prefix}.cram.crai.log",
    benchmark:
        "benchmark/{prefix}.cram.crai.tsv"
    shell:
        """
        exec > {log} 2>&1
        samtools index {input}
        """


rule helpers__samtools__faidx_fa:
    """samtools faidx of a plain FASTA"""
    input:
        "{prefix}.fa",
    output:
        "{prefix}.fa.fai",
    container:
        docker["helpers"]
    threads: esc("cpus", "helpers__samtools__faidx_fa")
    resources:
        runtime=esc("runtime", "helpers__samtools__faidx_fa"),
        mem_mb=esc("mem_mb", "helpers__samtools__faidx_fa"),
        cpus_per_task=esc("cpus", "helpers__samtools__faidx_fa"),
        slurm_partition=esc("partition", "helpers__samtools__faidx_fa"),
        gres=lambda wc, attempt: f"{get_resources(wc, attempt, 'helpers__samtools__faidx_fa')['nvme']}",
        attempt=esc("attempt", "helpers__samtools__faidx_fa"),
    log:
        "{prefix}.fa.fai.log",
    benchmark:
        "benchmark/{prefix}.fa.fai.tsv"
    shell:
        """
        exec > {log} 2>&1
        samtools faidx {input}
        """


rule helpers__samtools__faidx_fagz:
    """samtools faidx of a bgzipped FASTA"""
    input:
        "{prefix}.fa.gz",
    output:
        fai="{prefix}.fa.gz.fai",
        gzi="{prefix}.fa.gz.gzi",
    container:
        docker["helpers"]
    threads: esc("cpus", "helpers__samtools__faidx_fagz")
    resources:
        runtime=esc("runtime", "helpers__samtools__faidx_fagz"),
        mem_mb=esc("mem_mb", "helpers__samtools__faidx_fagz"),
        cpus_per_task=esc("cpus", "helpers__samtools__faidx_fagz"),
        slurm_partition=esc("partition", "helpers__samtools__faidx_fagz"),
        gres=lambda wc, attempt: f"{get_resources(wc, attempt, 'helpers__samtools__faidx_fagz')['nvme']}",
        attempt=esc("attempt", "helpers__samtools__faidx_fagz"),
    log:
        "{prefix}.fa.gz.log",
    benchmark:
        "benchmark/{prefix}.fa.gz.tsv"
    shell:
        """
        exec > {log} 2>&1
        samtools faidx {input}
        """


rule helpers__samtools__idxstats_cram:
    """samtools idxstats of a CRAM"""
    input:
        cram="{prefix}.cram",
        crai="{prefix}.cram.crai",
    output:
        tsv="{prefix}.idxstats.tsv",
    log:
        "{prefix}.idxstats.log",
    benchmark:
        "benchmark/{prefix}.idxstats.tsv"
    container:
        docker["helpers"]
    threads: esc("cpus", "helpers__samtools__idxstats_cram")
    resources:
        runtime=esc("runtime", "helpers__samtools__idxstats_cram"),
        mem_mb=esc("mem_mb", "helpers__samtools__idxstats_cram"),
        cpus_per_task=esc("cpus", "helpers__samtools__idxstats_cram"),
        slurm_partition=esc("partition", "helpers__samtools__idxstats_cram"),
        gres=lambda wc, attempt: f"{get_resources(wc, attempt, 'helpers__samtools__idxstats_cram')['nvme']}",
        attempt=esc("attempt", "helpers__samtools__idxstats_cram"),
    shell:
        """
        exec 2> {log}
        samtools idxstats {input.cram} > {output.tsv}
        """


rule helpers__samtools__flagstats_cram:
    """samtools flagstats of a CRAM"""
    input:
        cram="{prefix}.cram",
        crai="{prefix}.cram.crai",
    output:
        txt="{prefix}.flagstats.txt",
    log:
        "{prefix}.flagstats.log",
    benchmark:
        "benchmark/{prefix}.flagstats.tsv"
    container:
        docker["helpers"]
    threads: esc("cpus", "helpers__samtools__flagstats_cram")
    resources:
        runtime=esc("runtime", "helpers__samtools__flagstats_cram"),
        mem_mb=esc("mem_mb", "helpers__samtools__flagstats_cram"),
        cpus_per_task=esc("cpus", "helpers__samtools__flagstats_cram"),
        slurm_partition=esc("partition", "helpers__samtools__flagstats_cram"),
        gres=lambda wc, attempt: f"{get_resources(wc, attempt, 'helpers__samtools__flagstats_cram')['nvme']}",
        attempt=esc("attempt", "helpers__samtools__flagstats_cram"),
    shell:
        """
        exec 2> {log}
        samtools flagstats {input.cram} > {output.txt}
        """
