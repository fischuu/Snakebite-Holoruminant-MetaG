rule preprocess__samtools:
    """Collect the samtools stats and flagstats of every library on every host genome (made by preprocess__bowtie2__map)"""
    input:
        [
            HOST_MAPPING / genome / f"{sample_id}.{library_id}.{ext}"
            for genome in HOST_NAMES
            for sample_id, library_id in SAMPLE_LIBRARY
            for ext in ("stats.txt", "flagstats.txt")
        ],
