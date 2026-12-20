rule read_annotate__humann__run:
    """Gene families and pathways of one library with HUMAnN, from its reads and its MetaPhlAn profile"""
    input:
        forward_=CLEAN_FORWARD,
        reverse_=CLEAN_REVERSE,
        prot_dbs=features["databases"]["humann_prot_dbs"],
        nt_dbs=features["databases"]["humann_nt_dbs"],
        mp_out=METAPHLAN / "profiled" / "{sample_id}.{library_id}.txt",
    output:
        humann_out=HUMANN / "{sample_id}.{library_id}_genefamilies.tsv",
        pathabundance=HUMANN / "{sample_id}.{library_id}_pathabundance.tsv",
        pathcoverage=HUMANN / "{sample_id}.{library_id}_pathcoverage.tsv",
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
        save_disk=switch(params["read_annotate"]["humann"]["save_disk_space"], "read_annotate: humann: save_disk_space"),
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
        try_log={log}.try{resources.attempt}
        exec > "$try_log" 2>&1
        debug "threads={threads} out_folder={params.out_folder} save_disk={params.save_disk} additional_options={params.additional_options}"

        # With --remove-temp-output, HUMAnN keeps its temporary files in <name>_humann_temp_<random> next to its output,
        # and deletes them only in its last line. A failed job left them all behind, and each new attempt added its
        # own. So remove them however the job ends, and also what a killed job of this library couldn't remove.
        # before_exit is called when the command ends (see shell.prefix in the Snakefile), with the status it ended with.
        tmp={params.out_folder}/{params.out_name}_humann_temp_
        rm -rf "$tmp"*
        before_exit() {{
            if [ "$1" -ne 0 ]; then
                echo "HUMAnN's own log:"
                cat "$tmp"*/{params.out_name}.log 2> /dev/null || true
            fi
            rm -rf "$tmp"*
        }}

        mkdir "$tmp"input
        work=$(cd "$tmp"input && pwd)

        if [ "{params.save_disk}" = "True" ]; then
            # HUMAnN would unpack a compressed input, and write it once more if the read names have spaces. Give it the
            # reads the way it wants them, so that there is only one copy. The stand-ins for bowtie2 and DIAMOND
            # write less, and delete HUMAnN's files as soon as nothing needs them any more. The results are the same.
            reads="$work/reads.fastq"
            gzip -cd {input.forward_} {input.reverse_} | tr -d ' ' > "$reads"

            HUMANN_READS="$reads"
            HUMANN_REAL_BOWTIE2=$(command -v bowtie2)
            HUMANN_REAL_DIAMOND=$(command -v diamond)
            export HUMANN_READS HUMANN_REAL_BOWTIE2 HUMANN_REAL_DIAMOND
            cp {params.folder}/workflow/scripts/humann_save_disk/bowtie2 \
               {params.folder}/workflow/scripts/humann_save_disk/diamond "$work"
            chmod +x "$work/bowtie2" "$work/diamond"
            export PATH="$work:$PATH"
        else
            reads="$work/reads.fastq.gz"
            cat {input.forward_} {input.reverse_} > "$reads"
        fi
        debug "size of the joined reads: $(du -h "$reads" 2>/dev/null | cut -f1)"

        humann --input "$reads" --output {params.out_folder} \
               --threads {threads} \
               --protein-database {input.prot_dbs} \
               --nucleotide-database {input.nt_dbs} \
               --output-basename {params.out_name} \
               --taxonomic-profile {input.mp_out} \
               {params.additional_options}

        mv "$try_log" {log}
        """


rule read_annotate__humann__condense:
    """One table of all libraries for the gene families, and one for the pathways (humann_join_tables)

    The tables have one row per feature and one column per library. humann_join_tables takes a folder and a part of the
    file names, so it gets a folder with links to the listed tables only, and not HUMAnN's folder with all it holds.
    """
    input:
        genefamilies=[
            HUMANN / f"{sample_id}.{library_id}_genefamilies.tsv"
            for sample_id, library_id in SAMPLE_LIBRARY
        ],
        pathabundance=[
            HUMANN / f"{sample_id}.{library_id}_pathabundance.tsv"
            for sample_id, library_id in SAMPLE_LIBRARY
        ],
    output:
        genefamilies=HUMANN / "humann_genefamilies.tsv",
        pathabundance=HUMANN / "humann_pathabundance.tsv",
    log:
        HUMANN / "humann.log",
    benchmark:
        HUMANN / "benchmark/humann.tsv"
    container:
        docker["humann"]
    params:
        out_folder=HUMANN,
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
        exec > {log} 2>&1
        debug "joining $(echo {input.genefamilies} | wc -w) tables of each kind in {params.out_folder}"

        # job_tmp is one of the functions that every command starts with (shell.prefix in the Snakefile): a folder of
        # this job's own, removed however the job ends
        job_tmp links {params.out_folder}/join.XXXXXX
        mkdir "$links/genefamilies" "$links/pathabundance"
        for table in {input.genefamilies}; do
            ln -s "$(realpath "$table")" "$links/genefamilies/"
        done
        for table in {input.pathabundance}; do
            ln -s "$(realpath "$table")" "$links/pathabundance/"
        done

        humann_join_tables --input "$links/genefamilies" --output {output.genefamilies} --file_name genefamilies
        humann_join_tables --input "$links/pathabundance" --output {output.pathabundance} --file_name pathabundance
        """


rule read_annotate__humann:
    """The HUMAnN tables of every library, and the tables of all libraries together"""
    input:
        rules.read_annotate__humann__condense.output,
        [
            HUMANN / f"{sample_id}.{library_id}_pathcoverage.tsv"
            for sample_id, library_id in SAMPLE_LIBRARY
        ],
