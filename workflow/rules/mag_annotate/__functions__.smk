def phylophlan_sgb_database(part):
    """Return a params function for the "folder" or the "name" of PhyloPhlAn's SGB database, from features.yaml

    A features.yaml from before 0.6.11 has no "sgb" entry. There, SGB.Jun23 is expected next to the first database of
    the "phylophlan" list, which with the default paths is where the rule always looked before.
    """

    def value(wildcards):
        entries = features["databases"].get("phylophlan") or {}
        if "sgb" in entries:
            database = entries["sgb"]
        elif entries:
            neighbour = next(iter(entries.values()))
            database = os.path.join(os.path.dirname(neighbour.rstrip("/")), "SGB.Jun23")
        else:
            raise ValueError(
                "features.yaml needs the path of PhyloPhlAn's SGB database under databases: phylophlan: sgb:"
            )
        folder, name = os.path.split(database.rstrip("/"))
        return {"folder": folder or ".", "name": name}[part]

    return value


def bakta_options(settings):
    """Bakta's options from mag_annotate: bakta: of the params file: additional_options, and --meta with meta: True

    With meta: False the options are additional_options as they are, so that a project from before 0.9 keeps its
    params and Snakemake doesn't run Bakta again.
    """
    options, meta = settings["additional_options"], settings.get("meta", False)
    if not isinstance(meta, bool):
        raise ValueError(f'mag_annotate: bakta: meta is "{meta}" in params.yaml. It has to be True or False.')
    if meta and "--meta" not in options.split():
        return f"{options.rstrip()} --meta "
    return options
