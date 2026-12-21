# Making links takes no time, so it runs where Snakemake runs and not as a job of the cluster. Links get no checksums
localrules:
    reads__link__run,


rule reads__link__run:
    """Symlink one sample's raw reads under the name <sample_id>.<library_id>_1.fq.gz, and _2"""
    input:
        forward_=get_forward,
        reverse_=get_reverse,
    output:
        forward_=READS / "{sample_id}.{library_id}_1.fq.gz",
        reverse_=READS / "{sample_id}.{library_id}_2.fq.gz",
    log:
        READS / "{sample_id}.{library_id}.log"
    benchmark:
        READS / "benchmark/{sample_id}.{library_id}.tsv"
    container:
        docker["reads"]
    shell:
        """
        exec > {log} 2>&1
        debug "sample={wildcards.sample_id} library={wildcards.library_id} forward={input.forward_} reverse={input.reverse_}"
        ln --symbolic "$(readlink --canonicalize {input.forward_})" {output.forward_}
        ln --symbolic "$(readlink --canonicalize {input.reverse_})" {output.reverse_}
        """

rule reads__link:
    """Symlink every sample/library's raw reads listed in samples.tsv"""
    input:
        [
            READS / f"{sample_id}.{library_id}_{end}.fq.gz"
            for sample_id, library_id in SAMPLE_LIBRARY
            for end in (1, 2)
        ],
