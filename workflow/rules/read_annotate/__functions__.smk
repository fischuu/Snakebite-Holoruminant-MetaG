def kraken2_batches(libraries, batches):
    """The libraries of each Kraken2 job: [(batch, [(sample_id, library_id), ...])], without empty batches

    A library's batch depends only on its own name, so a new sample changes only the job that it falls into, and the
    other batches don't run again. With one batch, all libraries are classified in one job, as before version 0.9.
    """
    import zlib

    if isinstance(batches, bool) or not str(batches).strip().isdigit() or int(batches) < 1:
        raise ValueError(f'read_annotate: kraken2: batches is "{batches}" in params.yaml. It has to be a whole number of 1 or more.')
    batches = int(batches)
    found = {}
    for sample_id, library_id in libraries:
        found.setdefault(zlib.crc32(f"{sample_id}.{library_id}".encode()) % batches, []).append((sample_id, library_id))
    return sorted(found.items())


def kraken2_rule_name(batch, batches):
    """read_annotate__kraken2__assign with one batch, so that projects from before keep their rule, else one name per batch"""
    return "read_annotate__kraken2__assign" if int(batches) == 1 else f"read_annotate__kraken2__assign__batch{batch}"
