"""What build_checksums.py and check_resources.py share: the list of downloads and the format of the checksum lists"""

import gzip
import io
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
DOWNLOADS = os.path.join(HERE, "downloads.tsv")
COLUMNS = ["type", "size", "md5", "path", "link"]


class Download:
    """One line of downloads.tsv"""

    def __init__(self, url, folder):
        self.url = url
        self.folder = folder
        base = url.rstrip("/").rsplit("/", 1)[-1]
        self.is_archive = False
        for ending in (".tar.gz", ".tgz"):
            if base.endswith(ending):
                base, self.is_archive = base[: -len(ending)], True
        self.name = base

    def list_path(self, lists_dir):
        return os.path.join(lists_dir, self.name + ".tsv.gz")

    def matches(self, wanted):
        """True for no selection, the full name, or the part after the date, such as kraken2"""
        return not wanted or any(self.name == w or self.name.endswith("." + w) for w in wanted)


def select(downloads, wanted):
    """The downloads that the names select, all of them without names. Stops for a name that matches none of them:
    left out silently, a download would look built or checked when it wasn't"""
    unknown = [w for w in wanted if not any(d.matches([w]) for d in downloads)]
    if unknown:
        print("No download is called %s. The names are:" % ", ".join(unknown))
        for download in downloads:
            print("  " + download.name)
        sys.exit(2)
    return [d for d in downloads if d.matches(wanted)]


def read_downloads(path=DOWNLOADS):
    downloads = []
    with open(path) as handle:
        for number, line in enumerate(handle, 1):
            line = line.rstrip("\n")
            if not line.strip() or line.startswith("#"):
                continue
            fields = line.split("\t")
            if len(fields) != 2:
                raise SystemExit("%s, line %d: expected url and folder, separated by a tab" % (path, number))
            downloads.append(Download(fields[0], fields[1]))
    return downloads


def normal_path(path):
    """A member name as a relative path: without ./ in front and / at the end"""
    while path.startswith("./"):
        path = path[2:]
    return path.rstrip("/")


def write_list(path, header, entries):
    """Write a checksum list. gzip without a time stamp, so that the same content gives the same file."""
    temporary = path + ".tmp"
    with open(temporary, "wb") as raw:
        with gzip.GzipFile(filename="", mode="wb", fileobj=raw, mtime=0) as packed:
            with io.TextIOWrapper(packed, encoding="utf-8", newline="\n") as out:
                out.write("# Checksums of every file in an official download of Snakebite-Holoruminant-MetaG\n")
                for key, value in header:
                    out.write("# %s\t%s\n" % (key, value))
                out.write("\t".join(COLUMNS) + "\n")
                for name in sorted(entries):
                    kind, size, md5, link = entries[name]
                    out.write("%s\t%d\t%s\t%s\t%s\n" % (kind, size, md5, name, link))
    os.replace(temporary, path)


def read_list(path):
    """Return the header as a dict, and the entries as tuples (type, size, md5, path, link)"""
    header, entries = {}, []
    with gzip.open(path, "rt", encoding="utf-8") as handle:
        for line in handle:
            line = line.rstrip("\n")
            if line.startswith("# "):
                key, _, value = line[2:].partition("\t")
                if value:
                    header[key] = value
            elif line.startswith("type\t"):
                continue
            elif line:
                kind, size, md5, name, link = line.split("\t")
                entries.append((kind, int(size), md5, name, link))
    return header, entries


def human(size):
    size = float(size)
    for unit in ("B", "KB", "MB", "GB", "TB"):
        if size < 1000 or unit == "TB":
            return ("%d %s" % (size, unit)) if unit == "B" else ("%.1f %s" % (size, unit))
        size /= 1000
