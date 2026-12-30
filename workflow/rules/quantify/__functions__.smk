def coverm_settings(mode):
    """The settings of CoverM for one mode, and where they are in the params file, for the messages

    "genome" and "contig" are for the MAG catalogue (quantify), "assembly" is for the contigs of the assemblies
    (contig_annotate).
    """
    if mode == "assembly":
        return params["contig_annotate"]["coverm"], "contig_annotate: coverm"
    return params["quantify"]["coverm"][mode], f"quantify: coverm: {mode}"


def coverm_methods(mode):
    """The methods of one mode (see coverm_settings) from the params file, as CoverM gets them in one call

    Stops for the two methods that CoverM only takes alone, and that don't give one column per library.
    """
    settings, place = coverm_settings(mode)
    methods = settings["methods"]
    if isinstance(methods, str):
        methods = methods.split()
    methods = [str(method) for method in methods or []]
    where = f"{place}: methods in the params file"
    if not methods:
        raise ValueError(
            f"{where} is empty. CoverM needs at least one method, such as count."
        )
    twice = sorted({method for method in methods if methods.count(method) > 1})
    if twice:
        raise ValueError(f"{where} has {', '.join(twice)} more than once.")
    alone = sorted(set(methods) & {"coverage_histogram", "metabat"})
    if alone:
        raise ValueError(
            f"{where} has {', '.join(alone)}. CoverM takes this method only without the others, and it gives several "
            "columns per library, which the joined tables of this pipeline can't hold. Take it out."
        )
    return methods


def coverm_filters(mode):
    """CoverM's options for which reads count in one mode, from the params file. Empty if every mapped read counts"""
    settings, place = coverm_settings(mode)
    options = []
    if settings["proper_pairs_only"] is True:
        options.append("--proper-pairs-only")
    elif settings["proper_pairs_only"] is not False:
        raise ValueError(
            f"{place}: proper_pairs_only in the params file is {settings['proper_pairs_only']!r}. "
            "It can be true or false."
        )
    for setting in ("min_read_percent_identity", "min_read_aligned_percent"):
        value = settings[setting]
        if (
            isinstance(value, bool)
            or not isinstance(value, (int, float))
            or not 0 <= value <= 100
        ):
            raise ValueError(
                f"{place}: {setting} in the params file is {value!r}. It is a percentage from 0 to "
                "100, and 0 leaves the filter off."
            )
        if value > 0:
            options.append(f"--{setting.replace('_', '-')} {value:g}")
    return " ".join(options)


def coverm_library_tables(mode):
    """The CoverM tables of all libraries for one mode ("genome" or "contig"). Each has all methods"""
    return [
        COVERM / mode / f"{sample_id}.{library_id}.tsv"
        for sample_id, library_id in SAMPLE_LIBRARY
    ]
