rule assemble__maxbin2__run:
    """Bin the contigs of one assembly with MaxBin2, using one abundance value per contig"""
    input:
        contigs=CONTIGS,
        alignments=assembly_alignments,
    output:
        directory(MAXBIN2 / "{assembly_id}"),
    log:
        MAXBIN2 / "{assembly_id}.log",
    benchmark:
        MAXBIN2 / "benchmark/{assembly_id}.tsv"
    container:
        docker["assemble"]
    threads: esc("cpus", "assemble__maxbin2__run")
    resources:
        runtime=esc("runtime", "assemble__maxbin2__run"),
        mem_mb=esc("mem_mb", "assemble__maxbin2__run"),
        cpus_per_task=esc("cpus", "assemble__maxbin2__run"),
        slurm_partition=esc("partition", "assemble__maxbin2__run"),
        gres=lambda wc, attempt: f"{get_resources(wc, attempt, 'assemble__maxbin2__run')['nvme']}",
        attempt=esc("attempt", "assemble__maxbin2__run"),
    params:
        min_contig=params["assemble"]["maxbin"]["min_contig_len"],
        compression=COMPRESSION,
    shell:
        """
        exec > {log} 2>&1
        mkdir -p {output}
        debug "assembly_id={wildcards.assembly_id} threads={threads} min_contig={params.min_contig} bins={output}"

        # MaxBin2 asks for an abundance. That's the mean depth, column 7 of samtools coverage, and not column 5, which is
        # the number of covered bases, and so grows with the length of a contig.
        samtools coverage {input.alignments} | sed '/^#/d' | cut -f 1,7 > {output}/maxbin2.coverage

        # A small or poor assembly may not allow bins: MaxBin2 then stops with an error, either as no contig is long
        # enough (FragGeneScan gets nothing), or as it finds too few marker genes to start. That's a result, and this
        # assembly then has no bins of MaxBin2. Other errors still stop the rule. As MaxBin2 ends with 0 after some of
        # them, such as a missing file, only its summary counts as success.
        long_contigs=$(zcat {input.contigs} | awk -v min={params.min_contig} '
            /^>/ {{ if (len >= min) n++; len = 0; next }}
            {{ len += length($0) }}
            END {{ if (len >= min) n++; print n + 0 }}')
        debug "contigs of at least {params.min_contig} bp: $long_contigs"
        if [ "$long_contigs" -eq 0 ]; then
            echo "WARNING: no contig of this assembly has {params.min_contig} bp or more, so it has no bins of MaxBin2"
            rm -f {output}/maxbin2.coverage
            exit 0
        fi

        # MaxBin2 checks its helper programs through a file tmp_<current second> in the working directory, which is
        # the project folder for all jobs. Two MaxBin2 jobs that started in the same second used the same file, and one
        # of them then stopped with "Cannot run Bowtie2" (with exit code 0, which used to pass as "no bins"). So it runs
        # in its own output folder, with absolute paths.
        contigs=$(realpath {input.contigs})
        out=$(realpath {output})
        status=0
        (
            cd "$out" &&
            run_MaxBin.pl -contig "$contigs" -abund "$out/maxbin2.coverage" -out "$out/maxbin2" \
                -min_contig_length {params.min_contig} -thread {threads}
        ) || status=$?
        if grep -q "the dataset cannot be binned" {log}; then
            echo "WARNING: MaxBin2 found too few marker genes in this assembly, so it has no bins of MaxBin2"
            find {output} -mindepth 1 -delete
            exit 0
        elif [ "$status" -ne 0 ] || [ ! -s {output}/maxbin2.summary ]; then
            echo "MaxBin2 failed (exit code $status). Its messages are above."
            exit 1
        fi

        # The rest of the pipeline expects <bin>.fa.gz, and only the bins stay
        find {output} -name "*.fasta" | while read -r bin; do
            mv "$bin" "${{bin%.fasta}}.fa"
            pigz -{params.compression} "${{bin%.fasta}}.fa"
        done
        rm -rf {output}/maxbin2.{{coverage,log,marker,noclass,summary,tooshort}} \
            {output}/maxbin2.marker_of_each_bin.tar.gz
        """


rule assemble__maxbin2:
    """Run MaxBin2 for every assembly"""
    input:
        expand(MAXBIN2 / "{assembly_id}", assembly_id=ASSEMBLIES),
