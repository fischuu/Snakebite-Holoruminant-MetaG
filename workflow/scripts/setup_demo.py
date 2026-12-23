#!/usr/bin/env python3
"""Set up a project with the demo data of this pipeline. This file is the same in all Snakebite pipelines.

    python3 workflow/scripts/setup_demo.py --list
    python3 workflow/scripts/setup_demo.py --project <new folder> [--account <SLURM account>] [--resources <folder>]

The demo is a fixed public dataset that goes through the whole pipeline, so that you see every step and every result
before you have data of your own, and so that a change of the pipeline or of the cluster can be tried on something known.
demo/README.md says what the data are, where they are from and how to cite them.

The script makes the project folder as for any project (a copy of config/ and of the run script), downloads the files of
demo/files.tsv and checks them against their checksums, takes the sample sheet and the other tables of the demo, and
changes the settings of demo/settings.tsv. It runs where there is a network, so on a login node, and starts nothing.
A second call with the same folder goes on where the first one stopped.

    --list             what would be downloaded, and from where, without doing anything
    --demo <name>      for a pipeline with several demos, which are the folders in demo/
    --account <name>   the SLURM account that pays for the jobs, for the profiles in config/profiles/
    --resources <dir>  a folder with databases and references that are there already: what is in it is linked into
                       resources/ of the project
    --with name=value  what a demo asks for by name, such as the folder of another project
    --no-download      only the folder and the configuration. It then says which files are missing

Only the Python standard library is used, from Python 3.6 on.
"""
import argparse
import gzip
import hashlib
import os
import re
import shutil
import sys
import tarfile
import time
import urllib.request
import zlib
from pathlib import Path

PIPELINE = Path(__file__).resolve().parents[2]
CHUNK = 1 << 20
TRIES = 5  # ENA refuses a connection now and then, so one refusal says little
NOTE = 250 * 1000 * 1000  # a long download says how far it is, each time that so many bytes have come
COLUMNS = ("path", "address", "bytes", "md5", "unpack", "records", "records_md5")
OWN = ("README.md", "files.tsv", "settings.tsv")  # what a demo folder has for this script. Everything else in it goes to config/
CITE = "Cite the data"


class Problem(Exception):
    """Something that the user has to know, without a traceback"""


def kit_folder(pipeline, name=None):
    """The folder of the demo: demo/, or demo/<name> if the pipeline has several"""
    demo = Path(pipeline) / "demo"
    several = sorted(p.name for p in demo.iterdir() if (p / "files.tsv").is_file()) if demo.is_dir() else []
    if name:
        if name not in several:
            raise Problem(f"There is no demo {name}. " + (f"There are: {', '.join(several)}" if several else "This pipeline has one demo, so leave --demo out"))
        return demo / name
    if several:
        raise Problem(f"This pipeline has several demos. Choose one with --demo: {', '.join(several)}")
    if not (demo / "files.tsv").is_file():
        raise Problem(f"{demo} has no files.tsv, so this pipeline has no demo yet")
    return demo


def table(path, columns):
    """The rows of a table with tabs as {column: value}. Lines with # and empty lines don't count, and the first other line has the names"""
    lines = [line for line in Path(path).read_text(encoding="utf-8").splitlines() if line.strip() and not line.startswith("#")]
    if not lines:
        return []
    names = lines[0].split("\t")
    if tuple(names) != tuple(columns):
        raise Problem(f"{path}: the columns are {', '.join(names)}, and should be {', '.join(columns)}")
    rows = []
    for line in lines[1:]:
        values = line.split("\t")
        if len(values) != len(names):
            raise Problem(f"{path}: this line has {len(values)} columns, and not {len(names)}: {line}")
        rows.append(dict(zip(names, (v.strip() for v in values))))
    return rows


def files_of(kit):
    """The files of a demo, with their numbers as numbers"""
    rows = table(Path(kit) / "files.tsv", COLUMNS)
    for row in rows:
        where = f"{kit}/files.tsv: {row['path']}"
        if not row["path"] or row["path"].startswith("/") or ".." in Path(row["path"]).parts:
            raise Problem(f"{where}: the path has to be inside of the project")
        if not re.match(r"(https|ftp)://", row["address"]):
            raise Problem(f"{where}: the address has to start with https:// or ftp://")
        if not re.fullmatch(r"[0-9a-f]{32}", row["md5"]):
            raise Problem(f"{where}: md5 has to be the 32 characters of the checksum of the file at the address")
        if row["unpack"] not in ("", "gunzip", "untar"):
            raise Problem(f"{where}: unpack is empty, gunzip or untar")
        if not row["bytes"].isdigit() or row["records"] and not row["records"].isdigit():
            raise Problem(f"{where}: bytes and records are whole numbers")
        if bool(row["records"]) != bool(row["records_md5"]) or row["records"] and row["unpack"]:
            raise Problem(f"{where}: records needs records_md5, which is the md5 of the text of these records, and no unpack")
        row["bytes"], row["records"] = int(row["bytes"]), int(row["records"] or 0)
    return rows


def settings_of(kit, given):
    """The settings of a demo as (file in config/, key, value). {name} in a value is what the user gives with --with name=value"""
    path, found = Path(kit) / "settings.tsv", []
    if not path.is_file():
        return found
    for row in table(path, ("file", "key", "value")):
        missing = [name for name in re.findall(r"\{(\w+)\}", row["value"]) if name not in given]
        if missing:
            raise Problem(f"This demo needs --with {missing[0]}=<value>. {kit}/README.md says what it is")
        found.append((row["file"], row["key"], re.sub(r"\{(\w+)\}", lambda m: given[m.group(1)], row["value"])))
    return found


def size(number):
    """A number of bytes for people"""
    for unit in ("bytes", "kB", "MB"):
        if number < 1000:
            return f"{number:.0f} {unit}" if unit == "bytes" else f"{number:.1f} {unit}"
        number /= 1000
    return f"{number:.1f} GB"


def citation(kit):
    """The part of the demo's README.md that says how to cite the data"""
    text = (Path(kit) / "README.md").read_text(encoding="utf-8") if (Path(kit) / "README.md").is_file() else ""
    part = re.search(r"(?ms)^## %s[^\n]*\n(.*?)(?=^## |\Z)" % CITE, text)
    return part.group(1).strip() if part else ""


# ---- The configuration ---------------------------------------------------------------------------------------------------

def comment_at(line):
    """Where the comment of a YAML line starts, or its length if it has none. A # inside of quotes is no comment"""
    quote = ""
    for place, character in enumerate(line):
        if quote:
            quote = "" if character == quote else quote
        elif character in "\"'":
            quote = character
        elif character == "#" and (place == 0 or line[place - 1] in " \t"):
            return place
    return len(line)


def set_value(text, key, value):
    """The text of a YAML file with another value for one key. The levels of the key have dots between them, as in reference.genome.
    The comment of the line stays, and what was below the key goes, as the new value replaces all of it."""
    wanted, lines, levels = key.split("."), text.split("\n"), []
    for number, line in enumerate(lines):
        entry = re.match(r"""( *)(["']?)([^\s"'#:-][^"':]*?)\2 *:(?= |$)""", line)
        if not entry:
            continue
        indent = len(entry.group(1))
        levels = [level for level in levels if level[0] < indent] + [(indent, entry.group(3))]
        if [name for _, name in levels] != wanted:
            continue
        end = last = number + 1
        while end < len(lines):  # what belongs to the key: deeper lines, and the items of a list, which may start at its own depth
            bare = lines[end].strip()
            deep = len(lines[end]) - len(lines[end].lstrip(" "))
            if bare and not bare.startswith("#"):
                if deep < indent or deep == indent and not bare.startswith("- "):
                    break
                last = end + 1
            end += 1
        rest = line[entry.end():]
        comment = rest[comment_at(rest):]
        lines[number:last] = [line[:entry.end()] + " " + value + ("  " + comment if comment else "")]
        return "\n".join(lines)
    raise Problem(f"has no setting {key}")


def set_line(path, pattern, line):
    """Replace the lines of a file that start like this. Says whether there was one"""
    text = Path(path).read_text(encoding="utf-8")
    new, found = re.subn(r"(?m)^(\s*)%s.*$" % pattern, lambda m: m.group(1) + line, text)
    if found:
        Path(path).write_text(new, encoding="utf-8")
    return bool(found)


def make_project(pipeline, project, account=""):
    """The folder of a project as for any other: config/ and the run script of the pipeline, with the paths of this project.
    Gives the name of the run script."""
    pipeline, project = Path(pipeline), Path(project)
    scripts = sorted(pipeline.glob("run_*.sh"))
    if not scripts:
        raise Problem(f"{pipeline} has no run script")
    (project / "tmp/apptainer").mkdir(parents=True, exist_ok=True)
    shutil.copytree(str(pipeline / "config"), str(project / "config"))
    set_line(project / "config/config.yaml", "pipeline_folder:", f'pipeline_folder: "{pipeline}/"')
    if account:
        for profile in sorted((project / "config/profiles").glob("*/config.yaml")):
            set_line(profile, "slurm_account:", f'slurm_account: "{account}"')
    run = project / scripts[0].name
    shutil.copy(str(scripts[0]), str(run))
    set_line(run, "projectFolder=", f'projectFolder="{project}"')
    for name in ("APPTAINER_TMPDIR", "APPTAINER_CACHEDIR"):
        set_line(run, f"export {name}=", f'export {name}="${{projectFolder}}/tmp/apptainer"')
    return run.name


def take_tables(kit, project):
    """The sample sheet and the other files of the demo go to config/. Gives their names"""
    taken = []
    for path in sorted(Path(kit).iterdir()):
        if path.is_file() and path.name not in OWN and not path.name.startswith("."):
            shutil.copy(str(path), str(Path(project) / "config" / path.name))
            taken.append(path.name)
    return taken


def apply_settings(project, settings):
    for file, key, value in settings:
        path = Path(project) / "config" / file
        if not path.is_file():
            raise Problem(f"The demo changes config/{file}, which this pipeline doesn't have")
        try:
            path.write_text(set_value(path.read_text(encoding="utf-8"), key, value), encoding="utf-8")
        except Problem as problem:
            raise Problem(f"config/{file} {problem}, which the demo wants to change")


def link_resources(source, target, needed):
    """Link what is in a folder of databases into resources/ of the project. A folder that the demo writes into is made, and
    what is in it is linked, so that nothing of the demo ends up in the shared folder. `needed` are the paths of the demo."""
    source, target = Path(source).resolve(), Path(target)
    target.mkdir(parents=True, exist_ok=True)
    for entry in sorted(source.iterdir()):
        there = target / entry.name
        below = [Path(*Path(n).parts[1:]) for n in needed if len(Path(n).parts) > 1 and Path(n).parts[0] == entry.name]
        if entry.name in [str(n) for n in needed]:
            continue  # the demo brings this one itself
        if below and entry.is_dir():
            link_resources(entry, there, below)
        elif not there.exists() and not there.is_symlink():
            os.symlink(str(entry), str(there))


def paths_in(text):
    """What looks like a path inside of the project in a YAML file: values without spaces that have a / and don't start with one"""
    found = []
    for line in text.splitlines():
        line = line[:comment_at(line)]
        for value in re.findall(r"""(?:^|[\s"'\[,])((?![\w.+-]+://)[\w.+-]+/[\w.+/-]*[\w.+-])(?=["'\s,\]]|$)""", line):
            if value not in found:
                found.append(value)
    return found


def missing(project, files):
    """What the project names and doesn't have: the files of the demo, and the paths in features.yaml, which can be a file, a
    folder or the start of the names of several files"""
    project = Path(project)
    names = [row["path"] for row in files]
    features = project / "config/features.yaml"
    names += [p for p in paths_in(features.read_text(encoding="utf-8")) if p not in names] if features.is_file() else []
    return [name for name in names if not list(project.glob(re.sub(r"([*?\[])", r"[\1]", name) + "*"))]


# ---- The downloads -------------------------------------------------------------------------------------------------------

def chunks_of(address, timeout=120):
    """What is at an address, piece by piece"""
    with urllib.request.urlopen(address, timeout=timeout) as answer:
        while True:
            chunk = answer.read(CHUNK)
            if not chunk:
                return
            yield chunk


def unpacked(chunks):
    """The text of a gzipped stream, piece by piece. Such a file can be several gzip files one after the other"""
    unpack, open_ = zlib.decompressobj(47), False
    for chunk in chunks:
        while chunk:
            text = unpack.decompress(chunk)
            chunk, open_ = b"", True
            if unpack.eof:
                chunk, unpack, open_ = unpack.unused_data, zlib.decompressobj(47), False
            if text:
                yield text
    if open_:
        raise Problem("ends in the middle of the compressed data")


def first_lines(pieces, lines):
    """The first lines of a text that comes in pieces, and nothing after them"""
    left = lines
    for text in pieces:
        if left <= 0:
            return
        parts = text.split(b"\n", left)
        if len(parts) > left:  # the last part is what follows the lines that are wanted
            yield text[:len(text) - len(parts[-1])]
            return
        left -= len(parts) - 1
        yield text
    if left > 0:
        raise Problem(f"has {(lines - left) // 4} records, and not the {lines // 4} that the demo takes")


def fetch(row, project, source=chunks_of, say=print):
    """Bring one file of the demo into the project, and check it. The file gets its name only when it is complete and right."""
    target = Path(project) / row["path"]
    part = target.with_name(target.name + ".part")
    target.parent.mkdir(parents=True, exist_ok=True)
    whole, kept, seen = hashlib.md5(), hashlib.md5(), 0

    def counted():
        nonlocal seen
        for chunk in source(row["address"]):
            if (seen + len(chunk)) // NOTE > seen // NOTE:
                say(f"            {size((seen + len(chunk)) // NOTE * NOTE)} of it are here")
            seen += len(chunk)
            whole.update(chunk)
            yield chunk

    for old in (part, target.with_name(target.name + ".unpacking")):
        remove(old)
    try:
        if row["records"]:
            with gzip.GzipFile(str(part), "wb", 6, mtime=0) as out:
                for text in first_lines(unpacked(counted()), 4 * row["records"]):
                    kept.update(text)
                    out.write(text)
            if kept.hexdigest() != row["records_md5"]:
                raise Problem(f"the first {row['records']} records have the md5 {kept.hexdigest()}, and not {row['records_md5']}")
        else:
            with open(str(part), "wb") as out:
                for piece in (unpacked(counted()) if row["unpack"] == "gunzip" else counted()):
                    out.write(piece)
            if seen != row["bytes"] or whole.hexdigest() != row["md5"]:
                raise Problem(f"{seen} bytes with the md5 {whole.hexdigest()} came, and not {row['bytes']} bytes with {row['md5']}")
            if row["unpack"] == "untar":
                folder = target.with_name(target.name + ".unpacking")
                unpack_archive(part, folder)
                part.unlink()
                part = folder
        part.rename(target)
    except zlib.error as problem:
        raise Problem(f"the compressed data are damaged: {problem}")
    finally:
        for old in (part, target.with_name(target.name + ".unpacking")):
            remove(old)
    say(f"  ok        {row['path']}")


def remove(path):
    """Take a file or a folder away, if it is there"""
    path = Path(path)
    if path.is_dir() and not path.is_symlink():
        shutil.rmtree(str(path))
    elif path.exists() or path.is_symlink():
        path.unlink()


def unpack_archive(archive, folder):
    """Unpack a tar archive into a folder. Nothing in it may leave the folder"""
    folder = Path(folder)
    with tarfile.open(str(archive)) as tar:
        for member in tar.getmembers():
            name = Path(member.name)
            if name.is_absolute() or ".." in name.parts or member.islnk() or member.issym() and (Path(member.linkname).is_absolute() or ".." in Path(member.linkname).parts):
                raise Problem(f"the archive has {member.name}, which points out of its folder")
        folder.mkdir(parents=True)
        try:
            tar.extractall(str(folder), filter="data")
        except TypeError:  # a Python before 3.12 doesn't know the filter, and the check above is what it has
            tar.extractall(str(folder))


def download(files, project, source=chunks_of, say=print, wait=10):
    """Bring all files of the demo that aren't there yet. Gives the number of files that couldn't be brought"""
    failed = 0
    for row in files:
        if (Path(project) / row["path"]).exists():
            say(f"  is there  {row['path']}")
            continue
        note = f"the first {row['records']} records of " if row["records"] else ""
        say(f"  loading   {row['path']}: {note}{size(row['bytes'])} from {row['address']}")
        for attempt in range(1, TRIES + 1):
            try:
                fetch(row, project, source, say)
                break
            except (Problem, OSError, EOFError, zlib.error, tarfile.TarError) as problem:
                say(f"  attempt {attempt} of {TRIES} failed: {problem}")
                if attempt == TRIES:
                    failed += 1
                else:
                    time.sleep(wait * attempt)  # a server that refuses gets more time each time
    return failed


# ---- The steps -----------------------------------------------------------------------------------------------------------

def show(kit, files, say=print):
    """What the demo would bring"""
    say(f"The demo in {kit}:\n")
    for row in files:
        note = f"the first {row['records']} records" if row["records"] else row["unpack"] or "as it is"
        say(f"  {row['path']}\n      {size(row['bytes'])}, {note}, from {row['address']}")
    part = sum(row["bytes"] for row in files if row["records"])
    if files:
        say(f"\n{len(files)} files, {size(sum(row['bytes'] for row in files))} at their addresses."
            + (f" Of {size(part)} of that, only the first records are loaded, so it is less." if part else ""))
    else:
        say("  It brings no files: it works on a project that is there already. README.md of the demo says which one.")
    if citation(kit):
        say(f"\n{CITE}:\n\n{citation(kit)}")


def set_up(pipeline, kit, project, account="", resources="", given=None, load=True, source=chunks_of, say=print):
    """Everything, in the order in which a failure does the least harm: first what is quick and can be wrong, then the downloads.
    Gives the number of things that are missing at the end."""
    pipeline, kit, project = Path(pipeline), Path(kit), Path(project)
    files, settings = files_of(kit), settings_of(kit, given or {})
    mark = project / "DEMO.md"
    if (project / "config").exists() and not mark.is_file():
        raise Problem(f"{project} has a config/ already, and it isn't from this script. Take a new folder")
    project.mkdir(parents=True, exist_ok=True)
    project = project.resolve()
    if mark.is_file():
        say(f"{project} is set up already, so only the files that are missing are loaded.")
        run = sorted(project.glob("run_*.sh"))[0].name
    else:
        if resources:
            if not Path(resources).is_dir():
                raise Problem(f"There is no folder {resources}")
            link_resources(resources, project / "resources", [Path(*Path(row["path"]).parts[1:]) for row in files if Path(row["path"]).parts[0] == "resources"])
        run = make_project(pipeline, project, account)
        taken = take_tables(kit, project)
        apply_settings(project, settings)
        say(f"Project folder: {project}\nFrom the demo:  {', '.join('config/' + name for name in taken) or 'no tables'}, and {len(settings)} settings")
        shutil.copy(str(kit / "README.md"), str(project / "DEMO.md"))  # the last step, so that a folder with it is complete
    failed = 0
    if load and files:
        say(f"\nThe files of the demo, {len(files)} in all:")
        failed = download(files, project, source, say)
    absent = missing(project, files)
    if absent:
        say("\nNot there:")
        for name in absent:
            mine = name in [row["path"] for row in files]
            say(f"  {name}" + ("" if mine else "   (not a part of the demo: see docs/02-Installation.md)"))
    if citation(kit):
        say(f"\n{CITE}:\n\n{citation(kit)}")
    say(f"\nWhat the data are and what to expect is in {project}/DEMO.md.")
    if not account:
        say("Set slurm_account in config/profiles/<cluster>/config.yaml, or give --account the next time.")
    say(f"Compare config/config.yaml (resource_sets) and {run} (module load, --singularity-args) with your cluster. Then:\n\n"
        f"  cd {project}\n  bash {run} -n      # what would run\n  bash {run}         # in tmux or screen, as it has to stay alive\n")
    return failed + len(absent)


def tell(text):
    """Say something at once, also when the output goes into a file"""
    print(text, flush=True)


def main(arguments=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--project", help="the folder to make for the demo")
    ap.add_argument("--demo", help="which demo, if the pipeline has several")
    ap.add_argument("--account", default="", help="the SLURM account that pays for the jobs")
    ap.add_argument("--resources", default="", help="a folder with databases and references that are there already")
    ap.add_argument("--with", dest="given", action="append", default=[], metavar="NAME=VALUE", help="what the demo asks for by name")
    ap.add_argument("--no-download", action="store_true", help="only the folder and the configuration")
    ap.add_argument("--list", action="store_true", help="only show what would be downloaded")
    a = ap.parse_args(arguments)
    try:
        kit = kit_folder(PIPELINE, a.demo)
        if a.list:
            show(kit, files_of(kit), tell)
            return 0
        if not a.project:
            ap.error("--project <new folder> is needed, or --list")
        given = dict(item.split("=", 1) for item in a.given if "=" in item)
        return 1 if set_up(PIPELINE, kit, a.project, a.account, a.resources, given, not a.no_download, say=tell) else 0
    except Problem as problem:
        print(f"ERROR: {problem}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
