rule read_annotate__humann__run:
    """Run HumanN3 over one sample"""
    input:
        forward_=CLEAN_FORWARD,
        reverse_=CLEAN_REVERSE,
        prot_dbs=features["databases"]["humann_prot_dbs"],
        nt_dbs=features["databases"]["humann_nt_dbs"],
        mp_out=METAPHLAN / "profiled" / "{sample_id}.{library_id}.txt",
    output:
        humann_out=HUMANN / "{sample_id}.{library_id}_genefamilies.tsv",
    log:
        HUMANN / "log" / "{sample_id}.{library_id}.log",
    benchmark:
        HUMANN / "benchmark" / "{sample_id}.{library_id}.tsv"
    container:
        docker["humann"]
    params:
        folder=config["pipeline_folder"],
        out_folder=HUMANN,
        out_name="{sample_id}.{library_id}",
        save_disk=params["read_annotate"]["humann"].get("save_disk_space", "True"),
        additional_options=params["read_annotate"]["humann"]["additional_options"],
    threads: esc("cpus", "read_annotate__humann__run")
    resources:
        runtime=esc("runtime", "read_annotate__humann__run"),
        mem_mb=esc("mem_mb", "read_annotate__humann__run"),
        cpus_per_task=esc("cpus", "read_annotate__humann__run"),
        slurm_partition=esc("partition", "read_annotate__humann__run"),
        gres=lambda wc, attempt: f"{get_resources(wc, attempt, 'read_annotate__humann__run')['nvme']}",
        attempt=esc("attempt", "read_annotate__humann__run"),
    shell:
        """
        echo "$(date) **Starting rule read_annotate__humann__run, attempt {resources.attempt}**" > {log}
        debug "threads={threads} out_folder={params.out_folder} save_disk={params.save_disk} additional_options={params.additional_options}" 2>> {log}

        # With --remove-temp-output, HUMAnN keeps its temporary files in <name>_humann_temp_<random> next to its output,
        # and deletes them only in its last line. A failed job left them all behind, and each new attempt added its
        # own. So remove them however the job ends, and also what a killed job of this library couldn't remove.
        tmp={params.out_folder}/{params.out_name}_humann_temp_
        rm -rf "$tmp"*
        cleanup() {{
            rc=$?
            if [ "$rc" -ne 0 ]; then
                echo "HUMAnN's own log:" >> {log}
                cat "$tmp"*/{params.out_name}.log >> {log} 2> /dev/null || true
            fi
            rm -rf "$tmp"*
            exit "$rc"
        }}
        trap cleanup EXIT
        trap 'exit 143' TERM INT

        mkdir "$tmp"input
        work=$(cd "$tmp"input && pwd)

        if [ "{params.save_disk}" = "True" ]; then
            # HUMAnN would unpack a compressed input, and write it once more if the read names have spaces. Give it the
            # reads the way it wants them, so that there is only one copy. The stand-ins for bowtie2 and DIAMOND
            # write less, and delete HUMAnN's files as soon as nothing needs them any more. The results are the same.
            reads="$work/reads.fastq"
            gzip -cd {input.forward_} {input.reverse_} 2>> {log} | tr -d ' ' > "$reads"

            HUMANN_READS="$reads"
            HUMANN_REAL_BOWTIE2=$(command -v bowtie2)
            HUMANN_REAL_DIAMOND=$(command -v diamond)
            export HUMANN_READS HUMANN_REAL_BOWTIE2 HUMANN_REAL_DIAMOND
            cp {params.folder}/workflow/scripts/humann_save_disk/bowtie2 \
               {params.folder}/workflow/scripts/humann_save_disk/diamond "$work" 2>> {log}
            chmod +x "$work/bowtie2" "$work/diamond"
            export PATH="$work:$PATH"
        else
            reads="$work/reads.fastq.gz"
            cat {input.forward_} {input.reverse_} > "$reads"
        fi
        debug "size of the joined reads: $(du -h "$reads" 2>/dev/null | cut -f1)" 2>> {log}

        humann --input "$reads" --output {params.out_folder} \
               --threads {threads} \
               --protein-database {input.prot_dbs} \
               --nucleotide-database {input.nt_dbs} \
               --output-basename {params.out_name} \
               --taxonomic-profile {input.mp_out} \
               {params.additional_options} \
        2>> {log} 1>&2

        echo "$(date) **Finished rule read_annotate__humann__run, attempt {resources.attempt}**" >> {log}
    """


rule read_annotate__humann__condense:
    """Aggregate all the HumanN results into a single table"""
    input:
        genefamily_data=[
            HUMANN / f"{sample_id}.{library_id}_genefamilies.tsv"
            for sample_id, library_id in SAMPLE_LIBRARY
        ],
    output:
        HUMANN / "humann_genefamilies.tsv",
    log:
        HUMANN / "humann.log",
    benchmark:
        HUMANN / "benchmark/humann.tsv"
    container:
        docker["humann"]
    params:
        input_dir=HUMANN,
    threads: esc("cpus", "read_annotate__humann__condense")
    resources:
        runtime=esc("runtime", "read_annotate__humann__condense"),
        mem_mb=esc("mem_mb", "read_annotate__humann__condense"),
        cpus_per_task=esc("cpus", "read_annotate__humann__condense"),
        slurm_partition=esc("partition", "read_annotate__humann__condense"),
        gres=lambda wc, attempt: f"{get_resources(wc, attempt, 'read_annotate__humann__condense')['nvme']}",
        attempt=esc("attempt", "read_annotate__humann__condense"),
    shell:
        """
        cat {input.genefamily_data} > {output} 2> {log}
        """


rule read_annotate__humann:
    input:
        rules.read_annotate__humann__condense.output,
