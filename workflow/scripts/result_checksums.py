#!/usr/bin/env python3
"""Checksums of the results, to check later that a copy or a move of them is complete and correct

The pipeline uses this file by itself: when a job has finished, it computes the md5 of the job's result files, and at
the end of the run these go into one list per folder, next to that folder. results/mag_annotate/gtdbtk/ has the list
results/mag_annotate/gtdbtk.md5. The lists have the format of md5sum, so this works without the pipeline too:
    cd results/mag_annotate && md5sum -c --quiet gtdbtk.md5

By hand, in the project folder or wherever the results were copied to:
    result_checksums.py check [FOLDER ...]   compare the files with the lists (default: results and Rreports)
    result_checksums.py make FOLDER ...      add the files that have no checksum yet, such as those of older runs
    result_checksums.py collect              add the checksums of jobs of a run that was killed before its end

Not in the lists: logs and benchmarks, which a repeated run changes, temporary files, and links, as the links to the raw
reads, whose content isn't in the results. Exit code of check: 0 all correct, 1 something is wrong, 2 nothing to check.
Only Python's standard library is used (3.6 or newer).
"""
import argparse
import hashlib
import os
import re
import sys
import time
from concurrent.futures import ThreadPoolExecutor

PENDING = os.path.join("results", ".checksums")  # one small file per finished job, until the end of the run
CHUNK = 8 << 20
EMPTY = hashlib.md5().hexdigest()
TIME_TO_SPARE = 120  # seconds before the end of a SLURM job at which computing checksums stops
RUN_RECORD = re.compile(r"(^|/)(benchmarks?|logs?)/|\.log$|\.try\d+$|benchmark[^/]*\.tsv$|(^|/)\.snakemake_timestamp$")


class OutOfTime(Exception):
    pass


def md5_of(path, deadline=None):
    digest = hashlib.md5()
    with open(path, "rb") as handle:
        while True:
            if deadline and time.time() > deadline:
                raise OutOfTime("not enough time left in the SLURM job")
            piece = handle.read(CHUNK)
            if not piece:
                return digest.hexdigest()
            digest.update(piece)


def files_below(folder):
    """All files in a folder, without links, logs and benchmarks"""
    for current, dirs, names in os.walk(folder):
        dirs.sort()
        for name in sorted(names):
            path = os.path.join(current, name)
            if not os.path.islink(path) and not RUN_RECORD.search(os.path.relpath(path, folder)):
                yield path


def list_of(path):
    """The list a result file belongs to: one per tool folder in results/<module>/, and one for Rreports/.
    None for a file outside of these."""
    parts = path.split("/")
    if parts[0] not in ("results", "Rreports") or len(parts) < 2:
        return None
    depth = min(3 if parts[0] == "results" else 1, len(parts) - 1)
    return "/".join(parts[:depth]) + ".md5"


def read_list(path):
    """{file name relative to the list's folder: md5}"""
    entries = {}
    with open(path, encoding="utf-8", errors="surrogateescape") as handle:
        for line in handle:
            match = re.match(r"^([0-9a-f]{32}) [ *](.+)\n?$", line)
            if match:
                entries[match.group(2)] = match.group(1)
    return entries


def write_atomically(path, text):
    """Other processes see either the old file or the complete new one"""
    unfinished = "%s.%d.tmp" % (path, os.getpid())
    with open(unfinished, "w", encoding="utf-8", errors="surrogateescape") as out:
        out.write(text)
    os.replace(unfinished, path)


def write_list(path, entries):
    write_atomically(path, "".join("%s  %s\n" % (entries[name], name) for name in sorted(entries)))


# ---------------------------------------------------------------------------------------------------------------------
# Used by the pipeline
# ---------------------------------------------------------------------------------------------------------------------
def after_job(rule, outputs, flags, threads):
    """Compute the checksums of a finished job's outputs. A problem here never fails the job, as its results are fine."""
    kept = [(str(path), flag) for path, flag in zip(outputs, flags) if "temp" not in flag and list_of(str(path))]
    if not kept:
        return
    # One line per output, so that collect() can also drop what an earlier run of the same job had there
    lines = ["output\t%s\t%s" % ("folder" if os.path.isdir(path) else "file", path) for path, flag in kept]
    try:
        found, empty = set(), set()
        for path, flag in kept:
            if os.path.isdir(path):
                found.update(files_below(path))
            elif os.path.islink(path):
                continue
            elif os.path.exists(path):
                found.add(path)
            elif "touch" in flag:  # Snakemake makes this empty file only after this
                empty.add(path)
        if any("\n" in path or "\\" in path for path in found):
            raise ValueError("a file name has a line break or a backslash")
        end = os.environ.get("SLURM_JOB_END_TIME", "")
        deadline = int(end) - TIME_TO_SPARE if end.isdigit() else None
        found = sorted(found, key=lambda path: -os.path.getsize(path))
        with ThreadPoolExecutor(max_workers=max(1, min(int(threads), 16))) as pool:
            sums = list(pool.map(lambda path: md5_of(path, deadline), found))
        lines += ["file\t%s\t%s" % pair for pair in zip(sums, found)]
        lines += ["file\t%s\t%s" % (EMPTY, path) for path in sorted(empty)]
    except Exception as error:
        print("WARNING: no checksums for the results of %s: %s" % (rule, error), file=sys.stderr)
        lines.append("error\t%s\t%s" % (rule, str(error).replace("\n", " ")))
    try:
        os.makedirs(PENDING, exist_ok=True)
        job = hashlib.md5("\n".join(path for path, flag in kept).encode("utf-8", "surrogateescape")).hexdigest()[:16]
        write_atomically(os.path.join(PENDING, "%s.%s.tsv" % (rule, job)), "".join(line + "\n" for line in lines))
    except OSError as error:
        print("WARNING: the checksums of the results of %s couldn't be written: %s" % (rule, error), file=sys.stderr)


def add_to_rule(rule):
    """Let a Snakemake rule compute the checksums of its results after each successful job.
    This doesn't change the rule's command, so Snakemake doesn't see a reason to run it again."""
    run = getattr(rule, "run_func", None)
    if run is None:
        return False
    flags = [set(getattr(output, "flags", None) or ()) for output in rule.output]

    def run_and_compute(input, output, params, wildcards, threads, *others, **named):
        run(input, output, params, wildcards, threads, *others, **named)
        after_job(rule.name, list(output), flags, threads)

    rule.run_func = run_and_compute
    return True


def collect():
    """Put the checksums of the finished jobs into the lists. Returns the number of lists written, and the problems."""
    if not os.path.isdir(PENDING):
        return 0, []
    jobs = [os.path.join(PENDING, name) for name in os.listdir(PENDING) if name.endswith(".tsv")]
    lists, problems = {}, []

    def entries_of(path):
        if path not in lists:
            lists[path] = read_list(path) if os.path.exists(path) else {}
        return lists[path]

    def name_in(path, list_path):
        return os.path.relpath(path, os.path.dirname(list_path) or ".")

    for job in sorted(jobs, key=os.path.getmtime):
        with open(job, encoding="utf-8", errors="surrogateescape") as handle:
            rows = [line.rstrip("\n").split("\t", 2) for line in handle]
        for kind, value, path in rows:
            if kind == "output" and value == "folder":
                target = list_of(path + "/.")
                entries, inside = entries_of(target), name_in(path, target) + "/"
                for name in [name for name in entries if name.startswith(inside)]:
                    del entries[name]
            elif kind == "output":
                entries_of(list_of(path)).pop(name_in(path, list_of(path)), None)
            elif kind == "error":
                problems.append("%s: %s" % (value, path))
        for kind, value, path in rows:
            if kind == "file":
                entries_of(list_of(path))[name_in(path, list_of(path))] = value
    written = 0
    for path, entries in lists.items():
        if entries:
            write_list(path, entries)
            written += 1
        elif os.path.exists(path):
            os.remove(path)
    for job in jobs:
        if os.path.exists(job):  # another run of the same project may have been faster
            os.remove(job)
    return written, problems


def at_the_end():
    """What the pipeline does at the end of a run, also of a failed one"""
    try:
        written, problems = collect()
    except Exception as error:
        print("WARNING: the checksums of the results couldn't be collected: %s" % error, file=sys.stderr)
        return
    if written:
        print("Checksums of the new results are in %d lists, such as results/<module>/<tool>.md5." % written, file=sys.stderr)
    for problem in problems:
        print("WARNING: no checksums for the results of %s" % problem, file=sys.stderr)
    if problems:
        print("To add them, run: result_checksums.py make <folder>", file=sys.stderr)


# ---------------------------------------------------------------------------------------------------------------------
# By hand
# ---------------------------------------------------------------------------------------------------------------------
def human(size):
    for unit in ("B", "KB", "MB", "GB"):
        if size < 1000:
            return "%.0f %s" % (size, unit) if unit == "B" else "%.1f %s" % (size, unit)
        size /= 1000.0
    return "%.1f TB" % size


def lists_for(folder):
    """The lists of a folder and of the folders in it. A list <folder>.md5 only has files of <folder>/, which tells it
    from the .md5 files that other programs write."""
    folder = folder.rstrip("/") or "/"
    candidates = [folder if folder.endswith(".md5") else folder + ".md5"]
    for base in [folder] + sorted(entry.path for entry in os.scandir(folder) if entry.is_dir()) if os.path.isdir(folder) else []:
        candidates += sorted(entry.path for entry in os.scandir(base) if entry.name.endswith(".md5") and entry.is_file())
    found = []
    for path in candidates:
        if os.path.isfile(path) and path not in found:
            entries, start = read_list(path), os.path.basename(path)[: -len(".md5")] + "/"
            if entries and all(name.startswith(start) for name in entries):
                found.append(path)
    return found


def check(folders, jobs):
    lists = []
    for folder in folders:
        lists += [path for path in lists_for(folder) if path not in lists]
    if not lists:
        print("No checksum lists for %s. 'make' creates them, for results that are known to be correct." % " ".join(folders))
        return 2
    if os.path.isdir(PENDING) and any(name.endswith(".tsv") for name in os.listdir(PENDING)):
        print("Some finished jobs aren't in the lists yet. If no run is going on, run 'collect' first.\n")
    broken = 0
    with ThreadPoolExecutor(max_workers=max(1, jobs)) as pool:
        for path in lists:
            started, base, entries = time.time(), os.path.dirname(path) or ".", read_list(path)

            def compare(name):
                try:
                    return None if md5_of(os.path.join(base, name)) == entries[name] else "CHANGED"
                except FileNotFoundError:
                    return "MISSING"
                except OSError as error:
                    return "UNREADABLE (%s)" % error.strerror

            folder = path[: -len(".md5")]
            if not os.path.isdir(folder):
                print("%-45s MISSING   the whole folder, %d files" % (folder, len(entries)), flush=True)
                broken += 1
                continue
            names = sorted(entries)
            problems = [(name, result) for name, result in zip(names, pool.map(compare, names)) if result]
            size = sum(os.path.getsize(os.path.join(base, name)) for name in names if os.path.isfile(os.path.join(base, name)))
            new = sum(os.path.relpath(file, base) not in entries for file in files_below(folder))
            print("%-45s %-8s  %d files, %s, %.0f s%s" % (folder, "BROKEN" if problems else "OK", len(names), human(size),
                  time.time() - started, ", and %d files without a checksum" % new if new else ""), flush=True)
            for name, result in problems[:20]:
                print("    %s  %s" % (result, os.path.join(base, name)))
            if len(problems) > 20:
                print("    and %d more. All of them: cd %s && md5sum -c --quiet %s" % (len(problems) - 20, base, os.path.basename(path)))
            broken += bool(problems)
    print("\n%d of %d folders are correct." % (len(lists) - broken, len(lists)))
    return 1 if broken else 0


def make(folders, jobs):
    wanted = {}
    for folder in folders:
        folder = os.path.relpath(folder)
        if not os.path.isdir(folder) or not list_of(folder.replace(os.sep, "/") + "/."):
            sys.exit("%s isn't a folder in results/ or Rreports/. Run this in the project folder." % folder)
        for path in files_below(folder):
            # Skipped: the pending files of jobs, and the lists themselves
            if not path.startswith(PENDING + "/") and not (path.endswith(".md5") and path in lists_for(path)):
                wanted.setdefault(list_of(path), []).append(path)
    with ThreadPoolExecutor(max_workers=max(1, jobs)) as pool:
        for path in sorted(wanted):
            base = os.path.dirname(path) or "."
            entries = read_list(path) if os.path.exists(path) else {}
            new = [file for file in wanted[path] if os.path.relpath(file, base) not in entries]
            entries.update(zip([os.path.relpath(file, base) for file in new], pool.map(md5_of, new)))
            if new:
                write_list(path, entries)
            print("%-45s %d files added, %d were there" % (path, len(new), len(entries) - len(new)), flush=True)
    return 0


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("action", choices=["check", "make", "collect"])
    parser.add_argument("folders", nargs="*", metavar="FOLDER")
    parser.add_argument("--jobs", type=int, default=8, help="files read at the same time (default: 8)")
    args = parser.parse_args()
    if args.action == "check":
        sys.exit(check(args.folders or ["results", "Rreports"], args.jobs))
    if args.action == "make":
        sys.exit(make(args.folders, args.jobs) if args.folders else "Which folders? Such as results/mag_annotate")
    written, problems = collect()
    print("%d lists written" % written)
    for problem in problems:
        print("No checksums for the results of %s" % problem)


if __name__ == "__main__":
    main()
