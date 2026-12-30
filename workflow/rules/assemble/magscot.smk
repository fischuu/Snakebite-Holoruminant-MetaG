# MAGScoT scores the bins of all binners by marker genes and refines them. The steps up to its run
# follow the MAGScoT manual (workflow/scripts/MAGScoT/README.md). Everything of one assembly stays
# in this folder:
_MAGSCOT_RUN = MAGSCOT / "{assembly_id}"


rule assemble__magscot__prodigal:
    """Predict the proteins of one assembly, with one prodigal per FASTA chunk"""
    input:
        CONTIGS,
    output:
        _MAGSCOT_RUN / "prodigal.faa",
    log:
        _MAGSCOT_RUN / "prodigal.log",
    benchmark:
        _MAGSCOT_RUN / "benchmark_prodigal.tsv"
    container:
        docker["assemble"]
    threads: esc("cpus", "assemble__magscot__prodigal")
    resources:
        runtime=esc("runtime", "assemble__magscot__prodigal"),
        mem_mb=esc("mem_mb", "assemble__magscot__prodigal"),
        cpus_per_task=esc("cpus", "assemble__magscot__prodigal"),
        slurm_partition=esc("partition", "assemble__magscot__prodigal"),
        gres=lambda wc, attempt: f"{get_resources(wc, attempt, 'assemble__magscot__prodigal')['nvme']}",
        attempt=esc("attempt", "assemble__magscot__prodigal"),
    shell:
        """
        try_log={log}.try{resources.attempt}
        exec 2> "$try_log"
        debug "assembly_id={wildcards.assembly_id} threads={threads} contigs={input} proteins={output}"

        # GNU parallel keeps control files in $TMPDIR. On this cluster the inherited value (and
        # config tmp_storage, which resolves to the same) is a per-job path of the real host /tmp,
        # which the container cannot see, because its /tmp is bind-mounted to the project's tmp/
        # folder (see --singularity-args in the run script). So use an own folder in the
        # container's /tmp, unique per job as that folder is shared by all running jobs (mktemp
        # makes a new, unique one), and removed however the job ends (job_tmp is a function of shell.prefix in the
        # Snakefile, which also keeps the log of a failed attempt).
        job_tmp TMPDIR "/tmp/magscot_prodigal.{wildcards.assembly_id}.XXXXXX"
        export TMPDIR
        debug "TMPDIR=$TMPDIR"

        zcat {input} \
            | parallel -j {threads} --block 1M --recstart '>' --pipe --keep-order \
                prodigal -p meta -a /dev/stdout -d /dev/null -o /dev/null \
            > {output}

        mv "$try_log" {log}
        """


rule assemble__magscot__hmmsearch:
    """Search the proteins of one assembly against one marker gene set of MAGScoT (Pfam or TIGRFAM)"""
    input:
        proteins=_MAGSCOT_RUN / "prodigal.faa",
        hmm=lambda wildcards: features["magscot"][f"{wildcards.marker_set}_hmm"],
    output:
        hits=_MAGSCOT_RUN / "{marker_set}.tblout.gz",
    log:
        _MAGSCOT_RUN / "{marker_set}.log",
    benchmark:
        _MAGSCOT_RUN / "benchmark_hmmsearch_{marker_set}.tsv"
    wildcard_constraints:
        marker_set="pfam|tigr",
    container:
        docker["assemble"]
    params:
        compression=COMPRESSION,
    threads: esc("cpus", "assemble__magscot__hmmsearch")
    resources:
        runtime=esc("runtime", "assemble__magscot__hmmsearch"),
        mem_mb=esc("mem_mb", "assemble__magscot__hmmsearch"),
        cpus_per_task=esc("cpus", "assemble__magscot__hmmsearch"),
        slurm_partition=esc("partition", "assemble__magscot__hmmsearch"),
        gres=lambda wc, attempt: f"{get_resources(wc, attempt, 'assemble__magscot__hmmsearch')['nvme']}",
        attempt=esc("attempt", "assemble__magscot__hmmsearch"),
    shell:
        """
        exec > {log} 2>&1
        hits={output.hits}
        debug "assembly_id={wildcards.assembly_id} marker_set={wildcards.marker_set} threads={threads} hmm={input.hmm}"

        hmmsearch -o /dev/null --tblout "${{hits%.gz}}" --noali --notextw --cut_nc --cpu {threads} \
            {input.hmm} {input.proteins}
        pigz -{params.compression} -f -p {threads} "${{hits%.gz}}"
        """


rule assemble__magscot__marker_table:
    """Write the marker gene hits in MAGScoT's format: protein, marker, e-value"""
    input:
        tigr=_MAGSCOT_RUN / "tigr.tblout.gz",
        pfam=_MAGSCOT_RUN / "pfam.tblout.gz",
    output:
        _MAGSCOT_RUN / "hmm.tblout",
    log:
        _MAGSCOT_RUN / "hmm.log",
    benchmark:
        _MAGSCOT_RUN / "benchmark_join_hmms.tsv"
    container:
        docker["assemble"]
    threads: esc("cpus", "assemble__magscot__marker_table")
    resources:
        runtime=esc("runtime", "assemble__magscot__marker_table"),
        mem_mb=esc("mem_mb", "assemble__magscot__marker_table"),
        cpus_per_task=esc("cpus", "assemble__magscot__marker_table"),
        slurm_partition=esc("partition", "assemble__magscot__marker_table"),
        gres=lambda wc, attempt: f"{get_resources(wc, attempt, 'assemble__magscot__marker_table')['nvme']}",
        attempt=esc("attempt", "assemble__magscot__marker_table"),
    shell:
        """
        exec > {log} 2>&1
        debug "tigr={input.tigr} pfam={input.pfam} table={output}"

        # A set without hits is a file of comments only, which is fine: awk skips them. TIGRFAM names
        # the marker in column 3, Pfam in column 4.
        {{
            zcat {input.tigr} | awk -v OFS='\t' '!/^#/ {{ print $1, $3, $5 }}'
            zcat {input.pfam} | awk -v OFS='\t' '!/^#/ {{ print $1, $4, $5 }}'
        }} > {output}
        """


rule assemble__magscot__merge_contig_to_bin:
    """List the contigs of every bin of CONCOCT, MaxBin2 and MetaBAT2: bin, contig, binner"""
    input:
        concoct=CONCOCT / "{assembly_id}",
        maxbin2=MAXBIN2 / "{assembly_id}",
        metabat2=METABAT2 / "{assembly_id}",
    output:
        _MAGSCOT_RUN / "contigs_to_bin.tsv",
    log:
        _MAGSCOT_RUN / "contigs_to_bin.log",
    benchmark:
        _MAGSCOT_RUN / "benchmark_merge_contig_to_bin.tsv"
    container:
        docker["assemble"]
    threads: esc("cpus", "assemble__magscot__merge_contig_to_bin")
    resources:
        runtime=esc("runtime", "assemble__magscot__merge_contig_to_bin"),
        mem_mb=esc("mem_mb", "assemble__magscot__merge_contig_to_bin"),
        cpus_per_task=esc("cpus", "assemble__magscot__merge_contig_to_bin"),
        slurm_partition=esc("partition", "assemble__magscot__merge_contig_to_bin"),
        gres=lambda wc, attempt: f"{get_resources(wc, attempt, 'assemble__magscot__merge_contig_to_bin')['nvme']}",
        attempt=esc("attempt", "assemble__magscot__merge_contig_to_bin"),
    shell:
        """
        exec > {log} 2>&1
        debug "assembly_id={wildcards.assembly_id} table={output}"

        bins_of() {{
            find "$2" -type f -name "*.fa.gz" | while read -r bin; do
                zcat "$bin" | awk -v bin="bin_$(basename "$bin")" -v binner="$1" -v OFS='\t' \
                    'sub(/^>/, "") {{ print bin, $1, binner }}'
            done
        }}

        {{
            bins_of concoct {input.concoct}
            bins_of maxbin2 {input.maxbin2}
            bins_of metabat2 {input.metabat2}
        }} > {output}
        """


rule assemble__magscot__add_semibin2:
    """Add the bins of SemiBin2 to the table of the other binners: bin, contig, binner

    It is a rule of its own so that the table of the three binners, and with it MAGScoT, stays as it is in a project
    without SemiBin2, and Snakemake runs nothing again there.
    """
    input:
        contigs_to_bin=_MAGSCOT_RUN / "contigs_to_bin.tsv",
        semibin2=SEMIBIN2 / "{assembly_id}",
    output:
        _MAGSCOT_RUN / "contigs_to_bin.semibin2.tsv",
    log:
        _MAGSCOT_RUN / "contigs_to_bin.semibin2.log",
    benchmark:
        _MAGSCOT_RUN / "benchmark_add_semibin2.tsv"
    container:
        docker["assemble"]
    threads: esc("cpus", "assemble__magscot__add_semibin2")
    resources:
        runtime=esc("runtime", "assemble__magscot__add_semibin2"),
        mem_mb=esc("mem_mb", "assemble__magscot__add_semibin2"),
        cpus_per_task=esc("cpus", "assemble__magscot__add_semibin2"),
        slurm_partition=esc("partition", "assemble__magscot__add_semibin2"),
        gres=lambda wc, attempt: f"{get_resources(wc, attempt, 'assemble__magscot__add_semibin2')['nvme']}",
        attempt=esc("attempt", "assemble__magscot__add_semibin2"),
    shell:
        """
        exec > {log} 2>&1
        debug "assembly_id={wildcards.assembly_id} table={output}"

        {{
            cat {input.contigs_to_bin}
            find {input.semibin2} -type f -name "*.fa.gz" | sort | while read -r bin; do
                zcat "$bin" | awk -v bin="bin_$(basename "$bin")" -v OFS='\t' \
                    'sub(/^>/, "") {{ print bin, $1, "semibin2" }}'
            done
        }} > {output}
        """


rule assemble__magscot__run:
    """Score and refine the bins of one assembly with MAGScoT

    A poor assembly can leave MAGScoT with nothing to refine. That is no reason to stop the pipeline, so the rule
    then goes on with empty tables, and a WARNING in the log says which case it was: no bin of any binner, no marker
    gene in the assembly, fewer contigs in bins than bins, bins of one binner only (MAGScoT then only scores them), or
    no bin with a score at the threshold. MAGScoT ends normally in all of them. If it ends with an error, something
    else is wrong, and the rule fails.
    """
    input:
        contigs_to_bin=refiner_bin_table(
            params["assemble"],
            _MAGSCOT_RUN / "contigs_to_bin.tsv",
            _MAGSCOT_RUN / "contigs_to_bin.semibin2.tsv",
        ),
        markers=_MAGSCOT_RUN / "hmm.tblout",
    output:
        _MAGSCOT_RUN / "magscot.gtdb_rel207_ar53.out",
        _MAGSCOT_RUN / "magscot.gtdb_rel207_bac120.out",
        _MAGSCOT_RUN / "magscot.refined.contig_to_bin.out",
        _MAGSCOT_RUN / "magscot.refined.out",
        _MAGSCOT_RUN / "magscot.scores.out",
    log:
        _MAGSCOT_RUN / "magscot.log",
    benchmark:
        _MAGSCOT_RUN / "benchmark_run.tsv"
    container:
        docker["assemble"]
    params:
        prefix=lambda w: MAGSCOT / w.assembly_id / "magscot",
        settings=params["assemble"]["magscot"],
        script_folder=SCRIPT_FOLDER,
    threads: esc("cpus", "assemble__magscot__run")
    resources:
        runtime=esc("runtime", "assemble__magscot__run"),
        mem_mb=esc("mem_mb", "assemble__magscot__run"),
        cpus_per_task=esc("cpus", "assemble__magscot__run"),
        slurm_partition=esc("partition", "assemble__magscot__run"),
        gres=lambda wc, attempt: f"{get_resources(wc, attempt, 'assemble__magscot__run')['nvme']}",
        attempt=esc("attempt", "assemble__magscot__run"),
    shell:
        """
        exec > {log} 2>&1
        debug "assembly_id={wildcards.assembly_id} settings={params.settings}"

        if [ ! -s {input.contigs_to_bin} ]; then
            echo "WARNING: no binner found a bin in this assembly, so MAGScoT has nothing to refine"
            touch {output}
            exit 0
        fi

        if [ ! -s {input.markers} ]; then
            echo "WARNING: no marker gene of MAGScoT was found in this assembly, so its bins can't be scored, and it has no bins"
            touch {output}
            exit 0
        fi

        status=0
        Rscript --vanilla {params.script_folder}/MAGScoT/MAGScoT.R -i {input.contigs_to_bin} \
            --hmm {input.markers} -o {params.prefix} -t {params.settings[threshold]} \
            {params.settings[extra]} || status=$?
        if [ "$status" -ne 0 ]; then
            echo "MAGScoT failed (exit code $status). Its messages are above. An assembly without good bins doesn't end"
            echo "this way. If it stopped in a round of bin merging, set assemble: magscot: extra to \"--n_iter=1\" in"
            echo "the params file."
            exit 1
        fi

        # MAGScoT ends normally and without its refined tables when it has nothing to refine
        if [ ! -s {params.prefix}.refined.contig_to_bin.out ]; then
            if grep -q "smaller than in the column 'Bin ID'" {log}; then
                echo "WARNING: this assembly has fewer contigs in bins than bins, which MAGScoT doesn't refine, so it has no bins"
            elif grep -q "Aborting execution" {log}; then
                echo "MAGScoT didn't accept its input. Its message is above."
                exit 1
            elif grep -q "Only output from one binning" {log}; then
                echo "WARNING: only one binner found bins in this assembly. MAGScoT then scores them and refines nothing, so this assembly has no bins"
            else
                echo "WARNING: MAGScoT found no bin with a score of {params.settings[threshold]} or more, so this assembly has no bins"
            fi
        fi

        touch {output}
        """


rule assemble__magscot__label_contigs:
    """Write the refined bin into the contig ids, keeping only the contigs that are in a bin"""
    input:
        contigs=CONTIGS,
        refined=_MAGSCOT_RUN / "magscot.refined.contig_to_bin.out",
    output:
        table=_MAGSCOT_RUN / "magscot.reformat.tsv",
        binned_contigs=MAGSCOT / "{assembly_id}.fa.gz",
    log:
        _MAGSCOT_RUN / "magscot.rename.log",
    benchmark:
        _MAGSCOT_RUN / "benchmark_rename.tsv"
    container:
        docker["assemble"]
    threads: esc("cpus", "assemble__magscot__label_contigs")
    resources:
        runtime=esc("runtime", "assemble__magscot__label_contigs"),
        mem_mb=esc("mem_mb", "assemble__magscot__label_contigs"),
        cpus_per_task=esc("cpus", "assemble__magscot__label_contigs"),
        slurm_partition=esc("partition", "assemble__magscot__label_contigs"),
        gres=lambda wc, attempt: f"{get_resources(wc, attempt, 'assemble__magscot__label_contigs')['nvme']}",
        attempt=esc("attempt", "assemble__magscot__label_contigs"),
    params:
        script_folder=SCRIPT_FOLDER,
        compression=COMPRESSION,
    shell:
        """
        exec 2> {log}
        debug "assembly_id={wildcards.assembly_id} refined={input.refined} binned_contigs={output.binned_contigs}"
        python {params.script_folder}/label_binned_contigs.py {input.refined} {output.table} <(zcat {input.contigs}) \
            | pigz -{params.compression} > {output.binned_contigs}
        """


rule assemble__magscot:
    """Run MAGScoT for every assembly"""
    input:
        expand(MAGSCOT / "{assembly_id}.fa.gz", assembly_id=ASSEMBLIES),
