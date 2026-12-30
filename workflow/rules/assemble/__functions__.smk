# Read alignments against an assembly are stored as BAM or CRAM, see params.yaml
SAMTOOLS_OUTTYPE = params["assemble"]["samtools"]["out_type"].upper()
assert SAMTOOLS_OUTTYPE in {
    "BAM",
    "CRAM",
}, "params['assemble']['samtools']['out_type'] must be BAM or CRAM"
ALIGN_EXT = SAMTOOLS_OUTTYPE.lower()


def libraries_of_assembly(assembly_id):
    """(sample_id, library_id) of every library in one assembly"""
    members = samples[samples["assembly_id"] == assembly_id]
    return list(zip(members["sample_id"], members["library_id"]))


def assembly_reads(end, separator=None):
    """Function giving the reads of one mate (1 or 2) for all libraries of an assembly

    These are the decontaminated reads, or fastp's if no host is configured. With a separator
    they come as one string, the way MEGAHIT takes several libraries on its command line.
    """
    read_folder = CLEAN_READS if HOST_NAMES else FASTP

    def reads(wildcards):
        paths = [
            str(read_folder / f"{sample_id}.{library_id}_{end}.fq.gz")
            for sample_id, library_id in libraries_of_assembly(wildcards.assembly_id)
        ]
        return separator.join(paths) if separator else paths

    return reads


def assembly_alignments(wildcards):
    """Alignment of every library against one assembly (the input of the binners)"""
    return [
        ASSEMBLY_MAPPING
        / f"{wildcards.assembly_id}.{sample_id}.{library_id}.{ALIGN_EXT}"
        for sample_id, library_id in libraries_of_assembly(wildcards.assembly_id)
    ]


def assembly_bams(wildcards):
    """The mapped reads of every library on one assembly as BAM (assemble__bowtie2__bam), in the order of assembly_alignments"""
    return [
        ASSEMBLY_MAPPING
        / f"{wildcards.assembly_id}.{sample_id}.{library_id}.mapped.bam"
        for sample_id, library_id in libraries_of_assembly(wildcards.assembly_id)
    ]


def assembly_alignment_indexes(wildcards):
    """Index (.bai or .crai) of every file from assembly_alignments"""
    suffix = ".bai" if ALIGN_EXT == "bam" else ".crai"
    return [f"{alignment}{suffix}" for alignment in assembly_alignments(wildcards)]


def semibin2_settings(settings):
    """assemble: semibin2: of the params file without run, so that switching it doesn't make Snakemake bin again"""
    return {key: value for key, value in settings["semibin2"].items() if key != "run"}


def refiner_bin_table(settings, three_binners, four_binners):
    """The table of bins that MAGScoT or Binette takes: the one with SemiBin2, or if assemble: semibin2: run is False, the one of the
    three other binners, as in the versions before 0.10"""
    run = switch(settings["semibin2"]["run"], "assemble: semibin2: run")
    return four_binners if run == "True" else three_binners


def refiner_folder(refiner, folders):
    """The folder with the refined bins, {assembly_id}.fa.gz, of the tool that refiner in config.yaml names"""
    if refiner not in folders:
        raise ValueError(
            f'refiner is "{refiner}" in config.yaml. It has to be {" or ".join(folders)}.'
        )
    return folders[refiner]


# What dRep and mag_annotate take. A project set up before 0.10 has no refiner in its config.yaml, and used MAGScoT
REFINED_BINS = (
    refiner_folder(
        config.get("refiner", "magscot"), {"magscot": MAGSCOT, "binette": BINETTE}
    )
    / "{assembly_id}.fa.gz"
)


def drep_quality(settings):
    """checkm1 or checkm2, from assemble: drep: quality of the params file"""
    quality = settings.get("quality", "checkm1")
    if quality not in ("checkm1", "checkm2"):
        raise ValueError(
            f'assemble: drep: quality is "{quality}" in params.yaml. It has to be checkm1 or checkm2.'
        )
    return quality


def drep_settings(settings, quality_table):
    """The settings of dRep's command: assemble: drep: of the params file without quality, and with checkm2 the table of
    CheckM2 as --genomeInfo in extra

    With checkm1 they are the settings of the versions before 0.9, so that Snakemake doesn't run dRep again in a project
    from before.
    """
    own = {key: value for key, value in settings.items() if key != "quality"}
    if drep_quality(settings) == "checkm2":
        own["extra"] = f"{own.get('extra') or ''} --genomeInfo {quality_table}".strip()
    return own


def drep_quality_table(settings, quality_table):
    """[] with checkm1, else [the table of CheckM2], as an input of dRep"""
    return [quality_table] if drep_quality(settings) == "checkm2" else []
