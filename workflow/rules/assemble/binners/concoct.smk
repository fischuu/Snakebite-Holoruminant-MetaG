rule assemble__concoct__run:
    """Bin the contigs of one assembly with CONCOCT, following the steps of its manual"""
    input:
        contigs=CONTIGS,
        bams=assembly_bams,
    output:
        directory(CONCOCT / "{assembly_id}"),
    log:
        CONCOCT / "{assembly_id}.log",
    benchmark:
        CONCOCT / "benchmark/{assembly_id}.tsv"
    container:
        docker["concoct"]
    params:
        compression=COMPRESSION,
    threads: esc("cpus", "assemble__concoct__run")
    resources:
        runtime=esc("runtime", "assemble__concoct__run"),
        mem_mb=esc("mem_mb", "assemble__concoct__run"),
        cpus_per_task=esc("cpus", "assemble__concoct__run"),
        slurm_partition=esc("partition", "assemble__concoct__run"),
        gres=lambda wc, attempt: f"{get_resources(wc, attempt, 'assemble__concoct__run')['nvme']}",
        attempt=esc("attempt", "assemble__concoct__run"),
    shell:
        """
        exec > {log} 2>&1
        bins={output}
        mkdir -p "$bins"
        debug "assembly_id={wildcards.assembly_id} threads={threads} contigs={input.contigs} bins=$bins"

        echo "Cutting contigs into 10 kb pieces"
        cut_up_fasta.py <(zcat {input.contigs}) -c 10000 -o 0 --merge_last -b "$bins/contigs_10K.bed" \
            > "$bins/contigs_10K.fa"

        echo "Coverage of the pieces in each library, from its mapped reads"
        # CONCOCT wants an index next to each BAM. The BAM itself is removed when all its readers are done, so the index
        # goes next to a link in the folder of this job
        bams=()
        for mapped in {input.bams}; do
            bam="$bins/$(basename "${{mapped%.mapped.bam}}").bam"
            ln -s "$(realpath "$mapped")" "$bam"
            samtools index "$bam"
            bams+=("$bam")
        done
        debug "libraries=${{#bams[@]}}"
        concoct_coverage_table.py "$bins/contigs_10K.bed" "${{bams[@]}}" > "$bins/coverage_table.tsv"

        # CONCOCT stops with an error if fewer than two pieces have 1,000 bp or more, as in a small or poor assembly.
        # That's a result: this assembly then has no bins of CONCOCT. Other errors still stop the rule.
        echo "Clustering"
        status=0
        concoct --composition_file "$bins/contigs_10K.fa" --coverage_file "$bins/coverage_table.tsv" \
            -b "$bins/" --threads {threads} || status=$?
        if [ "$status" -ne 0 ]; then
            cat "$bins/log.txt" 2> /dev/null || true
            if grep -q "Not enough contigs pass the threshold filter" "$bins/log.txt" 2> /dev/null; then
                echo "WARNING: too few contigs of this assembly are long enough for CONCOCT, so it has no bins of CONCOCT"
                find "$bins" -mindepth 1 -delete
                exit 0
            fi
            echo "CONCOCT failed (exit code $status). Its log is above."
            exit 1
        fi

        echo "Back from pieces to whole contigs"
        merge_cutup_clustering.py "$bins/clustering_gt1000.csv" > "$bins/clustering_merged.csv"
        extract_fasta_bins.py <(zcat {input.contigs}) "$bins/clustering_merged.csv" --output_path "$bins"

        # Only the bins stay
        rm -f "$bins"/contigs_10K.* "$bins"/coverage_table.tsv "$bins"/*.csv "$bins"/*.txt \
            "${{bams[@]}}" "$bins"/*.bai
        pigz -{params.compression} "$bins"/*.fa
        """


rule assemble__concoct:
    """Run CONCOCT for every assembly"""
    input:
        expand(CONCOCT / "{assembly_id}", assembly_id=ASSEMBLIES),
