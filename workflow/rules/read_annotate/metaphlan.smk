rule read_annotate__metaphlan__run:
    """Taxonomic profile of one library with MetaPhlAn

    Without `metaphlan4_index` in features.yaml, MetaPhlAn takes the newest database that it finds in the folder, so
    the result depends on what is in the folder that day.
    """
    input:
        forward_=CLEAN_FORWARD,
        reverse_=CLEAN_REVERSE,
        data=features["databases"]["metaphlan4"],
    output:
        bt2_out=METAPHLAN / "bowtie2_out" / "{sample_id}.{library_id}.bz2",
        mp_out=METAPHLAN / "profiled" / "{sample_id}.{library_id}.txt",
    log:
        METAPHLAN / "log" / "{sample_id}.{library_id}.log",
    benchmark:
        METAPHLAN / "benchmark" / "{sample_id}.{library_id}.tsv"
    container:
        docker["preprocess"]
    threads: esc("cpus", "read_annotate__metaphlan__run")
    resources:
        runtime=esc("runtime", "read_annotate__metaphlan__run"),
        mem_mb=esc("mem_mb", "read_annotate__metaphlan__run"),
        cpus_per_task=esc("cpus", "read_annotate__metaphlan__run"),
        slurm_partition=esc("partition", "read_annotate__metaphlan__run"),
        gres=lambda wc, attempt: f"{get_resources(wc, attempt, 'read_annotate__metaphlan__run')['nvme']}",
        attempt=esc("attempt", "read_annotate__metaphlan__run"),
    params:
        tmp=config["tmp_storage"],
        # A project set up with an earlier version has no such line in its features.yaml
        index=(
            f"--index {features['databases']['metaphlan4_index']}"
            if features["databases"].get("metaphlan4_index")
            else ""
        ),
    shell:
        """
        exec > {log} 2>&1
        TMPDIR={params.tmp}
        debug "threads={threads} bowtie2db={input.data} bt2_out={output.bt2_out} index={params.index}"

        metaphlan {input.forward_},{input.reverse_} \
                  --bowtie2out {output.bt2_out} \
                  --nproc {threads} \
                  --input_type fastq \
                  -o {output.mp_out} \
                  --bowtie2db {input.data} \
                  {params.index}
        """


rule read_annotate__metaphlan__condense:
    """Aggregate all the metaphlan results into a single table"""
    input:
        profiled_data=[
            METAPHLAN / "profiled" / f"{sample_id}.{library_id}.txt"
            for sample_id, library_id in SAMPLE_LIBRARY
        ],
    output:
        METAPHLAN / "metaphlan_profiled.tsv",
    log:
        METAPHLAN / "metaphlan.log",
    benchmark:
        METAPHLAN / "benchmark/metaphlan.tsv"
    container:
        docker["preprocess"]
    threads: esc("cpus", "read_annotate__metaphlan__condense")
    resources:
        runtime=esc("runtime", "read_annotate__metaphlan__condense"),
        mem_mb=esc("mem_mb", "read_annotate__metaphlan__condense"),
        cpus_per_task=esc("cpus", "read_annotate__metaphlan__condense"),
        slurm_partition=esc("partition", "read_annotate__metaphlan__condense"),
        gres=lambda wc, attempt: f"{get_resources(wc, attempt, 'read_annotate__metaphlan__condense')['nvme']}",
        attempt=esc("attempt", "read_annotate__metaphlan__condense"),
    shell:
        """
        exec 2> {log}
        debug "merging $(echo {input.profiled_data} | wc -w) profiled tables"
        merge_metaphlan_tables.py {input.profiled_data} > {output}
        """


rule read_annotate__metaphlan:
    """The MetaPhlAn profile of every library, as one table"""
    input:
        rules.read_annotate__metaphlan__condense.output,
