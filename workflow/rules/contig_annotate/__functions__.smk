def eggnog_chunks(wildcards):
    """The numbers of the protein chunks of one assembly, in the order of the proteins

    They are only known once the checkpoint contig_annotate__prodigal__cut has cut the proteins. The numbers have
    seven digits, so sorting them as text is the order of the proteins.
    """
    folder = checkpoints.contig_annotate__prodigal__cut.get(**wildcards).output[0]
    return sorted(glob_wildcards(os.path.join(folder, "prodigal.chunk.{i}")).i)


def contig_annotate_aggregate_assembly_eggnog_search(wildcards):
    """eggNOG-mapper's hits of every chunk of one assembly"""
    return expand(
        CONTIG_EGGNOG / "{assembly_id}/Chunks/prodigal.chunk.{i}.emapper.seed_orthologs",
        i=eggnog_chunks(wildcards),
        assembly_id=wildcards.assembly_id,
    )


def contig_annotate_aggregate_annotations_eggnog_search(wildcards):
    """eggNOG-mapper's annotations of every chunk of one assembly"""
    return expand(
        CONTIG_EGGNOG / "{assembly_id}/Chunks/prodigal.chunk.{i}.emapper.annotations",
        i=eggnog_chunks(wildcards),
        assembly_id=wildcards.assembly_id,
    )
