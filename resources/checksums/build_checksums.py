#!/usr/bin/env python3
"""Build the checksum lists of the official downloads, for check_resources.py

Usage:
    python3 resources/checksums/build_checksums.py [--jobs N] [--force] [NAME ...]

Every download of downloads.tsv is fetched from the address that users download it from. It isn't saved, though, but
read as a stream, as the archive of kraken2 alone has 1 TB. On the way, the script computes the md5 of the download
itself, and of every file in the archive, which is exactly what a user gets with tar -xf, and writes the list
NAME.tsv.gz next to this file. NAME is the file name without .tar.gz, and can also be given without its date, such as
kraken2, to build only some lists.

A list that exists already is skipped, unless --force is given, so the script can just be started again after an
interruption. If the connection breaks, the download continues where it stopped. Only Python's standard library is
needed (3.6 or newer), plus pigz or gzip to decompress.
"""

import argparse
import hashlib
import http.client
import os
import shutil
import subprocess
import sys
import tarfile
import tempfile
import threading
import time
import urllib.error
import urllib.request
from concurrent.futures import ProcessPoolExecutor, as_completed
from datetime import date

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from checksums_common import DOWNLOADS, HERE, human, read_downloads, select, write_list  # noqa: E402

CHUNK = 4 << 20
RETRIES = 10
REPORT_EVERY = 300


def say(name, message):
    print("%s  %-32s %s" % (time.strftime("%H:%M:%S"), name, message), flush=True)


class SinkFailed(Exception):
    """The reader of the download stopped, so downloading further is pointless"""


def fetch(url, name, sink, status):
    """Give each piece of the download to sink. If the connection breaks, continue at the same byte."""
    done, total, tries, failed_at = 0, None, 0, -1
    while True:
        request = urllib.request.Request(url, headers={"User-Agent": "Snakebite-Holoruminant-MetaG checksums"})
        if done:
            request.add_header("Range", "bytes=%d-" % done)
        try:
            with urllib.request.urlopen(request, timeout=300) as response:
                if done and response.getcode() != 206:
                    raise RuntimeError("the server doesn't continue a download (no HTTP 206), so start again")
                if total is None and response.headers.get("Content-Length"):
                    total = int(response.headers["Content-Length"])
                    status["total"] = total
                while True:
                    piece = response.read(CHUNK)
                    if not piece:
                        break
                    try:
                        sink(piece)
                    except BaseException as error:
                        raise SinkFailed(error)
                    done += len(piece)
                    status["done"] = done
            if total is not None and done < total:
                raise IOError("the connection closed after %s of %s" % (human(done), human(total)))
            if total is not None and done > total:
                raise RuntimeError("got %d bytes, but the server announced %d" % (done, total))
            return done
        except urllib.error.HTTPError as error:
            if error.code < 500:
                raise RuntimeError("%s: HTTP %d %s" % (url, error.code, error.reason))
            problem = error
        except (IOError, OSError, http.client.HTTPException) as error:
            problem = error
        if done > failed_at:
            tries = 0
        failed_at = done
        tries += 1
        if tries > RETRIES:
            raise RuntimeError("download failed %d times at %s: %s" % (tries, human(done), problem))
        say(name, "connection problem at %s (%s), continuing in %d s" % (human(done), problem, 10 * tries))
        time.sleep(10 * tries)


def read_archive(stream, status):
    """md5 of every member of a tar stream. Hard links get the checksum of the file they point to."""
    entries = {}
    with tarfile.open(fileobj=stream, mode="r|") as archive:
        for member in archive:
            name = member.name
            if "\t" in name or "\n" in name or "\t" in member.linkname or "\n" in member.linkname:
                raise ValueError("a name with a tab or a line break can't go into the list: %r" % name)
            if member.isreg():
                digest, handle = hashlib.md5(), archive.extractfile(member)
                while True:
                    piece = handle.read(CHUNK)
                    if not piece:
                        break
                    digest.update(piece)
                entries[name] = ("f", member.size, digest.hexdigest(), "")
                status["files"] = status.get("files", 0) + 1
            elif member.islnk():
                target = entries.get(member.linkname)
                if target is None or target[0] != "f":
                    raise ValueError("%s is a hard link to %s, which isn't an earlier file" % (name, member.linkname))
                entries[name] = target
                status["files"] = status.get("files", 0) + 1
            elif member.isdir():
                entries[name] = ("d", 0, "", "")
            elif member.issym():
                entries[name] = ("l", 0, "", member.linkname)
            else:
                raise ValueError("%s is neither a file, a directory nor a link" % name)
    return entries


def decompressor():
    for program in ("pigz", "gzip"):
        path = shutil.which(program)
        if path:
            return [path, "-dc"]
    raise SystemExit("Neither pigz nor gzip was found, but one of them is needed to read the archives")


def reporter(name, status, stop):
    started = time.time()
    while not stop.wait(REPORT_EVERY):
        done, total = status.get("done", 0), status.get("total")
        share = " (%d %%)" % (100 * done / total) if total else ""
        speed = done / max(time.time() - started, 1)
        files = ", %d files so far" % status["files"] if "files" in status else ""
        say(name, "%s of %s read%s, %s/s%s" % (human(done), human(total) if total else "?", share, human(speed), files))


class TarStopped(Exception):
    """tar ended before it had the whole archive"""


class Tee:
    """Reads from a stream and gives every byte to a second program too, so that tar unpacks what is being listed"""

    def __init__(self, source, target):
        self.source, self.target, self.archive_ended = source, target, False

    def read(self, size=-1):
        data = self.source.read(size)
        if data and self.target:
            try:
                self.target.write(data)
            except OSError as error:
                if not self.archive_ended:
                    raise TarStopped(error)
                self.target = None  # tar has all it needs and may have gone: its exit code says how it went
        return data

    def close(self):
        try:
            self.target and self.target.close()
        except OSError as error:
            if not self.archive_ended:
                raise TarStopped(error)


def stream(download, status, unpack_to=None, keep=None):
    """Read one download as a stream. Returns its size, its md5 and the entries of its checksum list.
    With unpack_to, tar unpacks the same stream into this folder, or a plain file is saved there.
    With keep, the download itself is saved under this name as well."""
    name, digest = download.name, hashlib.md5()
    copy = open(keep + ".part", "wb") if keep else None
    if unpack_to:
        os.makedirs(unpack_to, exist_ok=True)
    try:
        if download.is_archive:
            unpack = subprocess.Popen(decompressor(), stdin=subprocess.PIPE, stdout=subprocess.PIPE, bufsize=CHUNK)
            problems, size, extract, source = [], [], None, unpack.stdout
            if unpack_to:
                complaints = tempfile.TemporaryFile()
                extract = subprocess.Popen(["tar", "-xf", "-", "-C", unpack_to], stdin=subprocess.PIPE, stderr=complaints, bufsize=CHUNK)
                source = Tee(unpack.stdout, extract.stdin)

            def feed(piece):
                digest.update(piece)
                if copy:
                    copy.write(piece)
                unpack.stdin.write(piece)

            def download_into_decompressor():
                try:
                    size.append(fetch(download.url, name, feed, status))
                except BaseException as error:  # handed to the main thread, which reports it
                    problems.append(error)
                finally:
                    try:
                        unpack.stdin.close()
                    except OSError:
                        pass

            def said_by_tar():
                complaints.seek(0)
                return complaints.read().decode(errors="replace").strip()[-2000:] or "it said nothing"

            loader = threading.Thread(target=download_into_decompressor, daemon=True)
            loader.start()
            try:
                entries = read_archive(source, status)
                if extract:
                    source.archive_ended = True
                while source.read(CHUNK):  # the end of the archive, which tar fills with zeros
                    pass
                if extract:
                    source.close()
            except BaseException as error:
                unpack.kill()
                loader.join()
                if extract and isinstance(error, TarStopped):
                    raise RuntimeError("tar stopped while unpacking into %s (exit code %d): %s" % (unpack_to, extract.wait(), said_by_tar()))
                if extract:
                    extract.kill()
                    extract.wait()
                if problems:
                    raise problems[0]
                raise
            loader.join()
            code = unpack.wait()
            if problems:
                if extract:
                    extract.kill()
                    extract.wait()
                raise problems[0]
            if code != 0:
                raise RuntimeError("%s ended with exit code %d" % (decompressor()[0], code))
            if extract and extract.wait() != 0:
                raise RuntimeError("tar couldn't unpack into %s (exit code %d): %s" % (unpack_to, extract.returncode, said_by_tar()))
            size = size[0]
        else:
            saved = open(os.path.join(unpack_to, name + ".part"), "wb") if unpack_to else None

            def feed(piece):
                digest.update(piece)
                if copy:
                    copy.write(piece)
                if saved:
                    saved.write(piece)

            try:
                size = fetch(download.url, name, feed, status)
            finally:
                if saved:
                    saved.close()
            if saved:
                os.replace(os.path.join(unpack_to, name + ".part"), os.path.join(unpack_to, name))
            entries = {name: ("f", size, digest.hexdigest(), "")}
    finally:
        if copy:
            copy.close()
    if keep:
        os.replace(keep + ".part", keep)
    return size, digest.hexdigest(), entries


def list_header(download, size, md5, entries, program):
    files = [entry for entry in entries.values() if entry[0] == "f"]
    return [
        ("url", download.url),
        ("folder", download.folder),
        ("download_bytes", size),
        ("download_md5", md5),
        ("files", len(files)),
        ("file_bytes", sum(entry[1] for entry in files)),
        ("built", "%s with %s" % (date.today().isoformat(), program)),
    ]


def build(download, lists_dir):
    """Download one file as a stream and write its checksum list. Returns a line for the summary."""
    name, started, status, stop = download.name, time.time(), {}, threading.Event()
    say(name, "started: %s" % download.url)
    watcher = threading.Thread(target=reporter, args=(name, status, stop), daemon=True)
    watcher.start()
    try:
        size, md5, entries = stream(download, status)
    finally:
        stop.set()
    files = [entry for entry in entries.values() if entry[0] == "f"]
    header = list_header(download, size, md5, entries, "build_checksums.py")
    write_list(download.list_path(lists_dir), header, entries)
    minutes = (time.time() - started) / 60
    say(name, "done in %.0f min: %d files, %s, download md5 %s" % (minutes, len(files), human(size), md5))
    return "%-45s %9d files  %10s  %s" % (name, len(files), human(sum(entry[1] for entry in files)), md5)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("names", nargs="*", help="only these downloads, such as kraken2 or 2025.04.04.kraken2")
    parser.add_argument("--jobs", type=int, default=2, help="downloads at the same time (default: 2)")
    parser.add_argument("--force", action="store_true", help="build lists that exist already again")
    parser.add_argument("--downloads", default=DOWNLOADS, help="list of downloads (default: downloads.tsv here)")
    parser.add_argument("--lists", default=HERE, help="folder of the checksum lists (default: this folder)")
    args = parser.parse_args()

    downloads = select(read_downloads(args.downloads), args.names)
    if not downloads:
        raise SystemExit("No downloads in %s" % args.downloads)
    todo = [d for d in downloads if args.force or not os.path.exists(d.list_path(args.lists))]
    for download in downloads:
        if download not in todo:
            say(download.name, "list exists, skipped (--force builds it again)")
    decompressor()

    finished, failed = [], []
    with ProcessPoolExecutor(max_workers=max(1, args.jobs)) as pool:
        jobs = {pool.submit(build, download, args.lists): download for download in todo}
        for job in as_completed(jobs):
            try:
                finished.append(job.result())
            except Exception as error:
                failed.append(jobs[job].name)
                say(jobs[job].name, "FAILED: %s" % error)

    print("\nBuilt %d lists, skipped %d, failed %d" % (len(finished), len(downloads) - len(todo), len(failed)))
    for line in sorted(finished):
        print("  " + line)
    if failed:
        print("Failed: %s. Start the script again to retry them." % ", ".join(sorted(failed)))
        sys.exit(1)


if __name__ == "__main__":
    main()
