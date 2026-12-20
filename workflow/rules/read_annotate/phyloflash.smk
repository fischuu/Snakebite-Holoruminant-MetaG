rule read_annotate__phyloflash__run:
    """The 16S and 18S rRNA reads of one library and their taxonomy, with phyloFlash

    phyloFlash writes into the folder it is started in, so it runs in a folder of this job's own, and its files are
    moved to their place when it is done. Its names can have no dot, so the library is <sample>_<library> here.
    """
    input:
        forward_=CLEAN_FORWARD,
        reverse_=CLEAN_REVERSE,
        phyloflash_dbs=PHYLOFLASH_DBS,
    output:
        phyloflash_out=PHYLOFLASH / "{sample_id}_{library_id}.phyloFlash.html",
        phyloflash_log=PHYLOFLASH / "{sample_id}_{library_id}.phyloFlash.log",
    log:
        PHYLOFLASH / "log" / "{sample_id}.{library_id}.log",
    benchmark:
        PHYLOFLASH / "benchmark" / "{sample_id}.{library_id}.tsv"
    container:
        docker["phyloflash"]
    threads: esc("cpus", "read_annotate__phyloflash__run")
    resources:
        runtime=esc("runtime", "read_annotate__phyloflash__run"),
        mem_mb=esc("mem_mb", "read_annotate__phyloflash__run"),
        cpus_per_task=esc("cpus", "read_annotate__phyloflash__run"),
        slurm_partition=esc("partition", "read_annotate__phyloflash__run"),
        gres=lambda wc, attempt: f"{get_resources(wc, attempt, 'read_annotate__phyloflash__run')['nvme']}",
        attempt=esc("attempt", "read_annotate__phyloflash__run"),
    params:
        lib="{sample_id}_{library_id}",
        outdir=PHYLOFLASH,
    shell:
        """
        exec > {log} 2>&1
        debug "threads={threads} lib={params.lib} dbhome={input.phyloflash_dbs} outdir={params.outdir}"

        # job_tmp is one of the functions that every command starts with (shell.prefix in the Snakefile)
        job_tmp work {params.outdir}/{params.lib}.work.XXXXXX
        dbhome=$(realpath {input.phyloflash_dbs})
        forward=$(realpath {input.forward_})
        reverse=$(realpath {input.reverse_})
        (
            cd "$work"
            phyloFlash.pl -dbhome "$dbhome" \
                          -lib {params.lib} -CPUs {threads} \
                          -read1 "$forward" \
                          -read2 "$reverse" \
                          -almosteverything
        )
        mv "$work"/{params.lib}.* {params.outdir}/
        """


rule read_annotate__phyloflash__condense:
    """The logs of phyloFlash for all libraries in one file"""
    input:
        phyloflash_logs=[
            PHYLOFLASH / f"{sample_id}_{library_id}.phyloFlash.log"
            for sample_id, library_id in SAMPLE_LIBRARY
        ],
    output:
        PHYLOFLASH / "phyloflash_all.log",
    log:
        PHYLOFLASH / "phyloflash.log",
    benchmark:
        PHYLOFLASH / "benchmark/phyloflash.tsv"
    container:
        docker["phyloflash"]
    threads: esc("cpus", "read_annotate__phyloflash__condense")
    resources:
        runtime=esc("runtime", "read_annotate__phyloflash__condense"),
        mem_mb=esc("mem_mb", "read_annotate__phyloflash__condense"),
        cpus_per_task=esc("cpus", "read_annotate__phyloflash__condense"),
        slurm_partition=esc("partition", "read_annotate__phyloflash__condense"),
        gres=lambda wc, attempt: f"{get_resources(wc, attempt, 'read_annotate__phyloflash__condense')['nvme']}",
        attempt=esc("attempt", "read_annotate__phyloflash__condense"),
    shell:
        """
        exec 2> {log}
        debug "logs=$(echo {input.phyloflash_logs} | wc -w) output={output}"
        cat {input.phyloflash_logs} > {output}
        """


rule read_annotate__phyloflash:
    """phyloFlash for every library, and the file with all its logs"""
    input:
        rules.read_annotate__phyloflash__condense.output,
