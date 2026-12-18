rule mag_annotate__bakta:
    """Run Bakta over the dereplicated mags"""
    input:
        contigs=MAG_CATALOGUE,
    output:
        tsv=BAKTA / "bakta.tsv",
        faa=BAKTA / "bakta.faa",
    log:
        BAKTA / "bakta.log",
    benchmark:
        BAKTA / "benchmark.tsv"
    container:
        docker["mag_annotate"]
    params:
        out_dir=BAKTA,
        db=features["databases"]["bakta"],
        options=params["mag_annotate"]["bakta"]["additional_options"],
    threads: esc("cpus", "mag_annotate__bakta")
    resources:
        runtime=esc("runtime", "mag_annotate__bakta"),
        mem_mb=esc("mem_mb", "mag_annotate__bakta"),
        cpus_per_task=esc("cpus", "mag_annotate__bakta"),
        slurm_partition=esc("partition", "mag_annotate__bakta"),
        gres=lambda wc, attempt: f"{get_resources(wc, attempt, 'mag_annotate__bakta')['nvme']}",
        attempt=esc("attempt", "mag_annotate__bakta"),
    shell:
        """
        # bakta's own tempfile handling is fine with the container's default
        # /tmp, but it spawns tRNAscan-SE as a subprocess, which does its own
        # independent $TMPDIR lookup for Infernal/cmsearch scratch files and
        # inherits whatever TMPDIR this shell has -- on this cluster that's a
        # SLURM-assigned per-job path that only exists on the real host /tmp,
        # not inside the container's bind-mounted one (same root cause as the
        # magscot/parallel fix). Point it at our own guaranteed-to-exist
        # subdirectory instead of trusting the inherited value.
        tmp_dir=$(mktemp -d "/tmp/bakta.XXXXXX")
        trap 'rm -rf "$tmp_dir"' EXIT
        trap 'exit 143' TERM INT
        export TMPDIR="$tmp_dir"

        bakta --db {params.db} \
              --force \
              --verbose \
              --output {params.out_dir} \
              --prefix bakta \
              --threads {threads} \
              {params.options} \
              {input.contigs} \
              > {log} 2>&1

        rm --recursive --force "$tmp_dir"

        # bakta's own invocation truncates {log}, so this diagnostic line has to
        # come after it rather than before, or it would be wiped out.
        debug "db={params.db} out_dir={params.out_dir} threads={threads} contigs={input.contigs} tmp_dir=$tmp_dir" 2>> {log}
        """


rule mag_annotate__bakta_mags__run:
    """Run Bakta over the binned contigs of one assembly

    An assembly can have no bin after MAGScoT, and Bakta stops with an error when it gets no contigs. That's no reason
    to stop the pipeline, so the rule then writes a table with only a header, and an empty protein file.
    """
    input:
        contigs=MAGSCOT / "{assembly_id}.fa.gz",
    output:
        tsv=BAKTAMAG / "bakta_{assembly_id}.tsv",
        faa=BAKTAMAG / "bakta_{assembly_id}.faa",
    log:
        BAKTAMAG / "bakta_{assembly_id}.log",
    benchmark:
        BAKTAMAG / "benchmark_{assembly_id}.tsv"
    container:
        docker["mag_annotate"]
    params:
        out_dir=BAKTAMAG,
        db=features["databases"]["bakta"],
        options=params["mag_annotate"]["bakta"]["additional_options"],
    threads: esc("cpus", "mag_annotate__bakta_mags__run")
    resources:
        runtime=esc("runtime", "mag_annotate__bakta_mags__run"),
        mem_mb=esc("mem_mb", "mag_annotate__bakta_mags__run"),
        cpus_per_task=esc("cpus", "mag_annotate__bakta_mags__run"),
        slurm_partition=esc("partition", "mag_annotate__bakta_mags__run"),
        gres=lambda wc, attempt: f"{get_resources(wc, attempt, 'mag_annotate__bakta_mags__run')['nvme']}",
        attempt=esc("attempt", "mag_annotate__bakta_mags__run"),
    shell:
        """
        n_contigs=$(zcat {input.contigs} | awk '/^>/ {{ n++ }} END {{ print n + 0 }}')
        if [ "$n_contigs" -eq 0 ]; then
            echo "WARNING: this assembly has no bins, so {input.contigs} is empty and Bakta has nothing to annotate" > {log}
            printf '#Sequence Id\tType\tStart\tStop\tStrand\tLocus Tag\tGene\tProduct\tDbXrefs\n' > {output.tsv}
            : > {output.faa}
            exit 0
        fi

        # See mag_annotate__bakta above: tRNAscan-SE (spawned by bakta as a
        # subprocess) does its own $TMPDIR lookup, which on this cluster
        # inherits a SLURM per-job path invisible inside the container's
        # bind-mounted /tmp. Use our own guaranteed-to-exist subdirectory.
        tmp_dir=$(mktemp -d "/tmp/bakta_mags.{wildcards.assembly_id}.XXXXXX")
        trap 'rm -rf "$tmp_dir"' EXIT
        trap 'exit 143' TERM INT
        export TMPDIR="$tmp_dir"

        bakta --db {params.db} \
              --force \
              --verbose \
              --output {params.out_dir} \
              --prefix bakta_{wildcards.assembly_id} \
              --threads {threads} \
              {params.options} \
              {input.contigs} \
              > {log} 2>&1

        rm --recursive --force "$tmp_dir"

        debug "assembly_id={wildcards.assembly_id} db={params.db} out_dir={params.out_dir} threads={threads} tmp_dir=$tmp_dir" 2>> {log}
        """


rule mag_annotate__bakta_mags:
    """Run Bakta over the dereplicated mags"""
    input:
        expand(BAKTAMAG / "bakta_{assembly_id}.faa", assembly_id=ASSEMBLIES),
