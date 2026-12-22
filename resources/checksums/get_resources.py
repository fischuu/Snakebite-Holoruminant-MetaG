#!/usr/bin/env python3
"""Download the databases and reference files, unpack them, and check what was unpacked

Usage:
    python3 resources/checksums/get_resources.py [--resources FOLDER] [--jobs N] [--archives FOLDER] [NAME ...]

Run it where resources/ is to be, such as in the project folder, or give the folder with --resources. Every download
of downloads.tsv is read once, as a stream from its official address, and three things happen to that one stream:

    1. tar unpacks it into its folder in resources/, as tar -xf does by hand. A plain file is saved there.
    2. The md5 of the download and of every file in it is computed. If the download has a checksum list already, the
       two have to agree, or the address serves another file than the one the list was made from. If it has none, the
       list is written (NAME.tsv.gz next to this file).
    3. Afterwards, every unpacked file is read from the disk and compared with these checksums.

So nothing is downloaded twice, the archives aren't saved (kraken2's alone has 1 TB), and a download only counts when
the files on the disk are those of the archive. With --archives, the downloads themselves are saved to that folder too.

What has passed is noted in resources/downloads_checked.tsv. A second start leaves these downloads out, as long as
their files are still there with the right size, so after an interruption just start the script again. Anything else
is downloaded again and replaces the files that are there: files of the same name are overwritten, others stay, and
check_resources.py lists those as extra. For a copy without any doubt, unpack into a new, empty folder.

NAME selects downloads as for the other scripts here, such as kraken2 gtdbtk. --force gets them even if they are
noted as checked. Only Python's standard library is needed (3.6 or newer), plus tar, and pigz or gzip.
"""

import argparse
import os
import sys
import threading
import time
from concurrent.futures import ProcessPoolExecutor, ThreadPoolExecutor, as_completed
from datetime import date

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from build_checksums import decompressor, list_header, reporter, say, stream  # noqa: E402
from check_resources import check_download  # noqa: E402
from checksums_common import DOWNLOADS, HERE, human, read_downloads, read_list, select, write_list  # noqa: E402

NOTED = "downloads_checked.tsv"
NOTED_COLUMNS = ("download", "download_md5", "files", "checked")


def read_noted(resources):
    """What earlier starts have unpacked and checked: {name: md5 of the download}"""
    path, noted = os.path.join(resources, NOTED), {}
    if os.path.exists(path):
        with open(path) as handle:
            for line in handle:
                fields = line.rstrip("\n").split("\t")
                if len(fields) == len(NOTED_COLUMNS) and fields[0] != NOTED_COLUMNS[0]:
                    noted[fields[0]] = fields
    return noted


def write_noted(resources, noted):
    path = os.path.join(resources, NOTED)
    with open(path + ".tmp", "w") as out:
        out.write("\t".join(NOTED_COLUMNS) + "\n")
        out.write("".join("\t".join(noted[name]) + "\n" for name in sorted(noted)))
    os.replace(path + ".tmp", path)


def as_entries(entries):
    """The entries of a stream, as read_list returns those of a list"""
    return [(kind, size, md5, name, link) for name, (kind, size, md5, link) in sorted(entries.items())]


def still_there(download, noted, lists_dir, resources):
    """True if an earlier start has checked this download, and its files are there with the right size"""
    path = download.list_path(lists_dir)
    if download.name not in noted or not os.path.exists(path):
        return False
    header, entries = read_list(path)
    if noted[download.name][1] != header.get("download_md5"):
        return False
    with ThreadPoolExecutor(max_workers=4) as pool:
        return check_download(download, header, entries, resources, False, pool)[0] == "OK"


def get(download, lists_dir, resources, archives, check_jobs):
    """Download, unpack and check one download. Returns (md5 of the download, number of files, line for the summary)"""
    name, started, status, stop = download.name, time.time(), {}, threading.Event()
    target = os.path.join(resources, download.folder)
    say(name, "started: %s into %s" % (download.url, os.path.normpath(target)))
    threading.Thread(target=reporter, args=(name, status, stop), daemon=True).start()
    keep = os.path.join(archives, download.url.rstrip("/").rsplit("/", 1)[-1]) if archives else None
    try:
        size, md5, entries = stream(download, status, unpack_to=target, keep=keep)
    finally:
        stop.set()
    entries, path = as_entries(entries), download.list_path(lists_dir)
    header = list_header(download, size, md5, {e[3]: (e[0], e[1], e[2], e[4]) for e in entries}, "get_resources.py")
    if os.path.exists(path):
        old_header, old_entries = read_list(path)
        if old_header.get("download_md5") != md5 or sorted(old_entries) != sorted(entries):
            write_list(path + ".new", header, {e[3]: (e[0], e[1], e[2], e[4]) for e in entries})
            raise RuntimeError(
                "the download isn't the one its checksum list was made from (md5 %s, the list has %s), so the address "
                "serves another file now. What came is unpacked, and its list is %s.new"
                % (md5, old_header.get("download_md5"), path)
            )
        listed = "agrees with its checksum list"
    else:
        write_list(path, header, {e[3]: (e[0], e[1], e[2], e[4]) for e in entries})
        listed = "checksum list written"
    files = sum(entry[0] == "f" for entry in entries)
    say(name, "unpacked, %s. Reading %d files from the disk (%s)" % (listed, files, human(dict(header)["file_bytes"])))
    with ThreadPoolExecutor(max_workers=max(1, check_jobs)) as pool:
        state, problems = check_download(download, dict(header), entries, resources, True, pool)
    if state != "OK":
        shown = "; ".join("%s: %s" % (problem[0], problem[1]) for problem in problems[:5])
        raise RuntimeError(
            "%d of the unpacked files aren't those of the archive (%s%s). check_resources.py --full %s lists them and "
            "prints the commands that get them again" % (len(problems), shown, ", ..." if len(problems) > 5 else "", name)
        )
    minutes = (time.time() - started) / 60
    say(name, "done in %.0f min: %d files on the disk are those of the download, md5 %s" % (minutes, files, md5))
    return md5, files, "%-45s %9d files  %10s  %s" % (name, files, human(dict(header)["file_bytes"]), listed)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("names", nargs="*", help="only these downloads, such as kraken2 or 2025.04.04.kraken2")
    parser.add_argument("--resources", default="resources", help="the resources folder, made if needed (default: resources)")
    parser.add_argument("--jobs", type=int, default=2, help="downloads at the same time (default: 2)")
    parser.add_argument("--check-jobs", type=int, default=4, help="files read at the same time when a download is checked (default: 4)")
    parser.add_argument("--archives", help="also save the downloads themselves to this folder")
    parser.add_argument("--force", action="store_true", help="also get what an earlier start has checked already")
    parser.add_argument("--downloads", default=DOWNLOADS, help="list of downloads (default: downloads.tsv here)")
    parser.add_argument("--lists", default=HERE, help="folder of the checksum lists (default: this folder)")
    args = parser.parse_args()

    downloads = select(read_downloads(args.downloads), args.names)
    if not downloads:
        raise SystemExit("No downloads in %s" % args.downloads)
    decompressor()
    os.makedirs(args.resources, exist_ok=True)
    if args.archives:
        os.makedirs(args.archives, exist_ok=True)
    print("Resources: %s\n" % os.path.abspath(args.resources), flush=True)

    noted = read_noted(args.resources)
    todo = []
    for download in downloads:
        if not args.force and still_there(download, noted, args.lists, args.resources):
            say(download.name, "checked on %s and still there, left out (--force gets it again)" % noted[download.name][3])
        else:
            todo.append(download)

    finished, failed = [], []
    with ProcessPoolExecutor(max_workers=max(1, args.jobs)) as pool:
        jobs = {pool.submit(get, d, args.lists, args.resources, args.archives, args.check_jobs): d for d in todo}
        for job in as_completed(jobs):
            name = jobs[job].name
            try:
                md5, files, line = job.result()
            except Exception as error:
                failed.append(name)
                noted.pop(name, None)
                say(name, "FAILED: %s" % error)
            else:
                finished.append(line)
                noted[name] = [name, md5, str(files), date.today().isoformat()]
            write_noted(args.resources, noted)

    print("\n%d downloads unpacked and checked, %d left out as checked before, %d failed"
          % (len(finished), len(downloads) - len(todo), len(failed)))
    for line in sorted(finished):
        print("  " + line)
    if failed:
        print("Failed: %s. Start the script again to get them." % ", ".join(sorted(failed)))
        sys.exit(1)


if __name__ == "__main__":
    main()
