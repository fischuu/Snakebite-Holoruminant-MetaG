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
