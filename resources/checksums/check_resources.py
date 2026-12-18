#!/usr/bin/env python3
"""Check the databases and reference files in resources/ against the checksum lists of the official downloads

Usage, in the project folder:
    python3 $PIPELINEFOLDER/resources/checksums/check_resources.py [--full] [--jobs N] [NAME ...]

Without --full, every file of every download must exist, be readable and have the right size, every symbolic link must
point where it did, and every directory must exist. This takes minutes, and it finds what a failed copy or move
usually leaves: missing, empty or cut-off files. --full also compares the md5 of every file, so it reads all 3 TB.

NAME restricts the check to some downloads, such as kraken2 or 2025.04.04.kraken2. Files in the folders of the
downloads that aren't part of any download are listed as extra, but don't count as an error, as tools may add files.

The details go to the folder resources_check/ (--report): problems.tsv, extra.tsv and, for each broken download, the
list of its files to extract again. The end of the output has the commands that repair a download by extracting only
those files from the official archive, as a stream, so the archive isn't saved. Downloads without a checksum list yet
are named and skipped. Exit code 0 means that everything is fine, 1 that something is broken, 2 that nothing was
broken, but not everything could be checked.
"""

import argparse
import hashlib
import os
import stat
import sys
import threading
import time
from concurrent.futures import ThreadPoolExecutor

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from checksums_common import DOWNLOADS, HERE, human, normal_path, read_downloads, read_list  # noqa: E402

CHUNK = 8 << 20
REPORT_EVERY = 120


def md5_of(path, progress):
    digest = hashlib.md5()
    with open(path, "rb") as handle:
        while True:
            piece = handle.read(CHUNK)
            if not piece:
                return digest.hexdigest()
            digest.update(piece)
            progress.add(len(piece))


class Progress:
    def __init__(self):
        self.lock, self.done = threading.Lock(), 0

    def add(self, count):
        with self.lock:
            self.done += count


def check_entry(root, entry, full, progress):
    """None if the entry is fine, otherwise (problem, expected, found)"""
    kind, size, md5, name, link = entry
    path = os.path.join(root, normal_path(name))
    if kind == "d":
        if os.path.isdir(path):
            return None
        return ("missing", "directory", "") if not os.path.lexists(path) else ("type", "directory", "not a directory")
    if kind == "l":
        if os.path.islink(path):
            target = os.readlink(path)
            return None if target == link else ("link", link, target)
        return ("missing", "link to " + link, "") if not os.path.lexists(path) else ("type", "link", "not a link")
    try:
        info = os.stat(path)
    except FileNotFoundError:
        if os.path.lexists(path):
            return ("link", "file", "broken link to " + os.readlink(path))
        return ("missing", "%d bytes" % size, "")
    except OSError as error:
        return ("unreadable", "%d bytes" % size, str(error))
    if not stat.S_ISREG(info.st_mode):
        return ("type", "file", "not a file")
    if info.st_size != size:
        return ("size", "%d bytes" % size, "%d bytes" % info.st_size)
    if not os.access(path, os.R_OK):
        return ("unreadable", "readable", "no permission to read")
    if full:
        try:
            found = md5_of(path, progress)
        except OSError as error:
            return ("unreadable", md5, str(error))
        if found != md5:
            return ("md5", md5, found)
    return None


def watch(name, progress, total, stop):
    while not stop.wait(REPORT_EVERY):
        print("    %s: %s of %s read" % (name, human(progress.done), human(total)), flush=True)


def check_download(download, header, entries, resources, full, pool):
    """Returns (status, problems), where problems are (problem, path, expected, found, member name)"""
    root = os.path.join(resources, download.folder)
    tops = sorted({normal_path(entry[3]).split("/")[0] for entry in entries} - {""})
    present = [top for top in tops if os.path.lexists(os.path.join(root, top))]
    if not present:
        return "NOT INSTALLED", [("not installed", os.path.join(download.folder, top), "", "", top) for top in tops]
    work = [entry for entry in entries if normal_path(entry[3])]
    if full:
        work.sort(key=lambda entry: -entry[1])  # the largest files first, so that the threads end together
    progress, stop = Progress(), threading.Event()
    if full:
        total = sum(entry[1] for entry in work if entry[0] == "f")
        threading.Thread(target=watch, args=(download.name, progress, total, stop), daemon=True).start()
    try:
        results = list(pool.map(lambda entry: check_entry(root, entry, full, progress), work, chunksize=64))
    finally:
        stop.set()
    problems = []
    for entry, result in zip(work, results):
        if result:
            problem, expected, found = result
            problems.append((problem, os.path.join(download.folder, normal_path(entry[3])), expected, found, entry[3]))
    return ("BROKEN" if problems else "OK"), problems


def find_extra(resources, downloads, expected):
    """Files and folders inside the top folders of the downloads that no download has"""
    extra = []
    for folder, top in sorted({(d.folder, t) for d, tops in downloads for t in tops}):
        start = os.path.join(resources, folder, top)
        if not os.path.isdir(start):
            continue
        for current, dirs, files in os.walk(start):
            relative = os.path.normpath(os.path.relpath(current, resources))
            keep = []
            for name in dirs:
                path = os.path.join(relative, name)
                if path in expected:
                    keep.append(name)
                else:
                    extra.append((path + "/", "folder"))
            dirs[:] = keep
            for name in files:
                path = os.path.join(relative, name)
                if path not in expected:
                    extra.append((path, "file"))
    return extra


def repair_command(download, resources, problems, report_dir, status):
    root = os.path.abspath(os.path.join(resources, download.folder))
    prefix = "mkdir -p %s && cd %s && " % (shell(root), shell(root))
    if not download.is_archive:
        return prefix + "wget -O %s %s" % (shell(download.name), shell(download.url))
    if status == "NOT INSTALLED":
        return prefix + "wget -qO- %s | tar -xzf -" % shell(download.url)
    names = {problem[4] for problem in problems}
    # A missing directory is only extracted on its own if it's empty in the archive: otherwise its files are listed,
    # and tar would extract all of a directory that's named.
    missing_dirs = {p[4] for p in problems if p[0] == "missing" and p[2] == "directory"}
    files = names - missing_dirs
    parents = set()
    for name in files:
        parts = normal_path(name).split("/")
        parents.update("/".join(parts[:depth]) for depth in range(1, len(parts)))
    files.update(d for d in missing_dirs if normal_path(d) not in parents)
    listing = os.path.abspath(os.path.join(report_dir, download.name + ".repair.txt"))
    with open(listing, "w") as out:
        out.write("".join(name + "\n" for name in sorted(files)))
    return prefix + "wget -qO- %s | tar -xzf - --verbatim-files-from -T %s" % (shell(download.url), shell(listing))


def shell(text):
    if text and all(c.isalnum() or c in "/._-+:=@%," for c in text):
        return text
    return "'" + text.replace("'", "'\\''") + "'"


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("names", nargs="*", help="only these downloads, such as kraken2 or 2025.04.04.kraken2")
    parser.add_argument("--resources", default="resources", help="the resources folder (default: resources)")
    parser.add_argument("--full", action="store_true", help="also compare the md5 of every file")
    parser.add_argument("--jobs", type=int, default=8, help="files checked at the same time (default: 8)")
    parser.add_argument("--report", default="resources_check", help="folder for the details (default: resources_check)")
    parser.add_argument("--downloads", default=DOWNLOADS, help="list of downloads (default: downloads.tsv here)")
    parser.add_argument("--lists", default=HERE, help="folder of the checksum lists (default: this folder)")
    args = parser.parse_args()

    if not os.path.isdir(args.resources):
        print("No folder %s here. Run this in the project folder, or give --resources." % args.resources)
        sys.exit(2)
    downloads = read_downloads(args.downloads)
    selected = [d for d in downloads if d.matches(args.names)]
    if not selected:
        print("No download matches %s" % " ".join(args.names))
        sys.exit(2)
    unlisted = [d.name for d in selected if not os.path.exists(d.list_path(args.lists))]
    downloads = [d for d in downloads if os.path.exists(d.list_path(args.lists))]
    selected = [d for d in selected if d.name not in unlisted]
    if unlisted:
        print("No checksum list yet, so not checked (build_checksums.py makes them): %s\n" % ", ".join(unlisted))
    if not selected:
        sys.exit(2)

    # Every download's paths count as expected, also of those not checked now, as some share a folder
    lists, expected = {}, set()
    for download in downloads:
        header, entries = read_list(download.list_path(args.lists))
        lists[download.name] = (header, entries)
        for entry in entries:
            if normal_path(entry[3]):
                expected.add(os.path.normpath(os.path.join(download.folder, normal_path(entry[3]))))
                parts = normal_path(entry[3]).split("/")
                for depth in range(1, len(parts)):  # folders that the archive doesn't list on their own
                    expected.add(os.path.normpath(os.path.join(download.folder, *parts[:depth])))

    mode = "full: existence, size and md5" if args.full else "quick: existence and size, --full also compares md5"
    print("Checking %d downloads in %s (%s)\n" % (len(selected), os.path.abspath(args.resources), mode), flush=True)
    os.makedirs(args.report, exist_ok=True)
    for old in os.listdir(args.report):
        if old.endswith(".repair.txt"):
            os.remove(os.path.join(args.report, old))

    results, all_problems, started = [], [], time.time()
    with ThreadPoolExecutor(max_workers=max(1, args.jobs)) as pool:
        for download in selected:
            header, entries = lists[download.name]
            began = time.time()
            status, problems = check_download(download, header, entries, args.resources, args.full, pool)
            counts = {}
            for problem in problems:
                counts[problem[0]] = counts.get(problem[0], 0) + 1
            detail = ", ".join("%d %s" % (n, kind) for kind, n in sorted(counts.items())) if status == "BROKEN" else ""
            size = "%s files, %s" % (header.get("files", "?"), human(header.get("file_bytes", 0)))
            print("%-45s %-14s %-24s %4.0f s  %s" % (download.name, status, size, time.time() - began, detail), flush=True)
            results.append((download, status, problems))
            all_problems.extend((download.name,) + problem[:4] for problem in problems)

    tops = [(d, sorted({normal_path(e[3]).split("/")[0] for e in lists[d.name][1]} - {""})) for d in selected]
    extra = find_extra(args.resources, [(d, t) for d, t in tops if d.is_archive], expected)

    with open(os.path.join(args.report, "problems.tsv"), "w") as out:
        out.write("download\tproblem\tpath\texpected\tfound\n")
        out.write("".join("\t".join(row) + "\n" for row in all_problems))
    with open(os.path.join(args.report, "extra.tsv"), "w") as out:
        out.write("path\tkind\n")
        out.write("".join("%s\t%s\n" % row for row in extra))

    broken = [(d, s, p) for d, s, p in results if s != "OK"]
    print("\n%d OK, %d broken, %d not installed, in %.0f min. %d extra files or folders (not an error)."
          % (sum(s == "OK" for _, s, _ in results), sum(s == "BROKEN" for _, s, _ in results),
             sum(s == "NOT INSTALLED" for _, s, _ in results), (time.time() - started) / 60, len(extra)))
    print("Details: %s/problems.tsv and %s/extra.tsv" % (args.report, args.report))
    if not broken:
        if unlisted:
            print("%d downloads weren't checked, as they have no checksum list yet." % len(unlisted))
        sys.exit(2 if unlisted else 0)
    print("\nTo repair, run these commands. They extract only the broken files from the official archive:\n")
    for download, status, problems in broken:
        print(repair_command(download, args.resources, problems, args.report, status))
    if not args.full:
        print("\nThis check compared sizes only. Run it with --full afterwards, which also compares the md5 of every file.")
    sys.exit(1)


if __name__ == "__main__":
    try:
        main()
    except BrokenPipeError:
        sys.exit(1)
