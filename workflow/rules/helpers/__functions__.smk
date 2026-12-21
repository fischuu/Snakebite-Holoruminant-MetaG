# --- Escalation functions ---

def get_escalation_order(rule_name):
    return ESCALATION_CONFIG.get(rule_name, ["small", "medium", "large"])

def get_resources(wildcards, attempt, rule_name):
    escalation_order = get_escalation_order(rule_name)
    profile_idx = min(attempt - 1, len(escalation_order) - 1)
    profile_name = escalation_order[profile_idx]
    resources = config["resource_sets"][profile_name].copy()

    # Ensure numeric types
    resources["runtime"] = int(resources["runtime"])
    resources["cpus"] = int(resources["cpus"])
    resources["mem_mb"] = int(resources["mem_mb"])
    resources["mem_per_cpu"] = int(resources["mem_mb"] / resources["cpus"])
    resources["nvme"] = resources["nvme"]
    resources["attempt"] = attempt
    return resources

def esc(key, rule_name):
    """Return a lambda for Snakemake resources/threads, bound to a specific rule name."""
    return lambda wc, attempt: get_resources(wc, attempt, rule_name)[key]

def esc_val(key, rule_name, attempt=1):
    return get_resources(None, attempt, rule_name)[key]


# --- What a user wrote into the configuration ---

def switch(value, name):
    """ "True" or "False" for a setting that switches something on or off, however it is written

    The commands compare such a setting with "True", so `true` without quotes or "yes" would count as off without a
    word. Anything that is neither on nor off stops the start.
    """
    text = str(value).strip().lower()
    if text in ("true", "yes", "on", "1"):
        return "True"
    if text in ("false", "no", "off", "0"):
        return "False"
    raise ValueError(f'The setting {name} is "{value}". It has to be "True" or "False".')


def escalation_lines_without_effect(escalation, working, collecting):
    """What to tell the user about lines of escalation.yaml that do nothing

    escalation: {rule: [resource sets]}. working: the rules that run a command. collecting: the rules that only ask
    for the results of others. A line for a rule that doesn't exist is ignored, so after a typo or a new name of a
    rule, the rule that was meant runs with the default sets.
    """
    problems = []
    unknown = sorted(set(escalation) - set(working) - set(collecting))
    if unknown:
        problems.append(
            "The file of the escalation has lines for rules that this configuration doesn't have: "
            + ", ".join(unknown)
            + ". If one of them is a typo or an old name, its rule runs with the default sets."
        )
    idle = sorted(set(escalation) & set(collecting))
    if idle:
        problems.append(
            "The file of the escalation has lines for rules that run no command, so the lines do nothing: "
            + ", ".join(idle)
        )
    return problems


def missing_resource_sets(escalation, resource_sets):
    """Why the run can't start because escalation.yaml names a resource set that config.yaml doesn't have, or None

    escalation: {rule: [resource sets]}. resource_sets: the resource_sets of config.yaml. Without this check, the first
    job of such a rule would stop with a KeyError, after the run has started.
    """
    missing = {}
    for rule_name, names in escalation.items():
        for name in names:
            if name not in resource_sets:
                missing.setdefault(name, []).append(rule_name)
    if not missing:
        return None
    return (
        "The file of the escalation names resource sets that resource_sets in config.yaml doesn't have: "
        + "; ".join(f"{name} (for {', '.join(sorted(rules))})" for name, rules in sorted(missing.items()))
        + ". Add them to config.yaml from the config.yaml of the pipeline, or name other sets in those lines."
    )


def refused_snakemake(version):
    """Why this version of Snakemake can't run the pipeline, or None if it can"""
    numbers = tuple(int(x) for x in re.findall(r"\d+", version)[:3])
    if numbers < (8, 0, 0):
        return (
            f"This is Snakemake {version}. The pipeline needs Snakemake 8 or newer, as it submits its jobs with the"
            " SLURM plugin, and is tested with 9.11 and 9.27."
        )
    if (9, 14, 0) <= numbers <= (9, 14, 4):
        return (
            f"This is Snakemake {version}. Versions 9.14.0 to 9.14.4 stop every SLURM job with 'assert"
            " self.workflow.is_main_process' (Snakemake issue 3853). Load 9.14.5 or newer in the run script."
        )
    return None
