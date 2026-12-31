rule assemble__semibin2__run:
    """Bin the contigs of one assembly with SemiBin2, which learns from the assembly itself what belongs together

    MAGScoT and Binette only take these bins with assemble: semibin2: run: "True" in the params file, see refiner_bin_table.
    """
    input:
        contigs=CONTIGS,
        bams=assembly_bams,
    output:
        directory(SEMIBIN2 / "{assembly_id}"),
    log:
        SEMIBIN2 / "{assembly_id}.log",
    benchmark:
        SEMIBIN2 / "benchmark/{assembly_id}.tsv"
    container:
        docker["semibin2"]
    params:
        settings=semibin2_settings(params["assemble"]),
    threads: esc("cpus", "assemble__semibin2__run")
    resources:
        runtime=esc("runtime", "assemble__semibin2__run"),
        mem_mb=esc("mem_mb", "assemble__semibin2__run"),
        cpus_per_task=esc("cpus", "assemble__semibin2__run"),
        slurm_partition=esc("partition", "assemble__semibin2__run"),
        gres=lambda wc, attempt: f"{get_resources(wc, attempt, 'assemble__semibin2__run')['nvme']}",
        attempt=esc("attempt", "assemble__semibin2__run"),
    shell:
        """
        try_log={log}.try{resources.attempt}
        exec > "$try_log" 2>&1
        debug "assembly_id={wildcards.assembly_id} threads={threads} settings={params.settings}"

        # SemiBin2 works in a folder of this job's own, which is removed however the job ends (job_tmp is a function of
        # shell.prefix in the Snakefile). Only the bins go into the results
        mkdir -p {output}
        job_tmp work {SEMIBIN2}/{wildcards.assembly_id}.work.XXXXXX
        mkdir "$work/tmp"

        # The models that come with SemiBin2 are for one library only. With more, it has to train its own
        environment="{params.settings[environment]}"
        bams=({input.bams})
        if [ -n "$environment" ] && [ "${{#bams[@]}}" -gt 1 ]; then
            echo "This assembly has ${{#bams[@]}} libraries, so SemiBin2 trains its own model instead of taking that of $environment"
            environment=""
        fi

        status=0
        SemiBin2 single_easy_bin -i {input.contigs} -b "${{bams[@]}}" -o "$work/out" \
            --min-len {params.settings[min_contig_len]} --threads {threads} --engine cpu --compression gz \
            --tmpdir "$work/tmp" ${{environment:+--environment "$environment"}} {params.settings[extra]} || status=$?

        # SemiBin2 stops with an error if an assembly is empty, or has fewer than four contigs that are long enough, or
        # none that is long enough to learn from. That's a result: this assembly then has no bins of SemiBin2. Other
        # errors still stop the rule.
        if [ "$status" -ne 0 ]; then
            if grep -qE "is empty\\. Please check inputs|but all are shorter than|contain\\(s\\) at least|so no must-link pairs can be generated" "$try_log"; then
                echo "WARNING: too few contigs of this assembly are long enough for SemiBin2, so it has no bins of SemiBin2"
                mv "$try_log" {log}
                exit 0
            fi
            echo "SemiBin2 failed (exit code $status). Its messages are above."
            exit 1
        fi

        # The names end with .fa.gz already, as the rest of the pipeline expects it. SemiBin2 lets only the owner read its
        # files, so they are written anew instead of moved, to get the usual rights of the project
        if [ -d "$work/out/output_bins" ]; then
            find "$work/out/output_bins" -name "*.fa.gz" | while read -r bin; do
                cat "$bin" > "{output}/$(basename "$bin")"
            done
        fi
        if [ -z "$(find {output} -name '*.fa.gz' -print -quit)" ]; then
            echo "WARNING: SemiBin2 formed no bins for this assembly"
        fi
        mv "$try_log" {log}
        """


rule assemble__semibin2:
    """Run SemiBin2 for every assembly"""
    input:
        expand(SEMIBIN2 / "{assembly_id}", assembly_id=ASSEMBLIES),
