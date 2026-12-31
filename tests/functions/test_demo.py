"""workflow/scripts/setup_demo.py, function by function, and the demo of this pipeline. This file is the same in all pipelines.

The first part plants a small demo in an empty folder and gives the script its files from memory or from a web server of
the test, so nothing is downloaded. The second part takes the real demo/ of this pipeline and sets up a project with it,
without its downloads: the settings have to exist in config/, and the sample sheet may only name files that the demo brings."""
import contextlib
import functools
import gzip
import hashlib
import http.server
import io
import json
import os
import re
import tarfile
import tempfile
import threading
import unittest
from pathlib import Path

from pipeline import ROOT, call, script

TAB = "\t"
HEAD = TAB.join(("path", "address", "bytes", "md5", "unpack", "records", "records_md5"))
FASTQ = b"".join(b"@r%d\nACGT\n+\nIIII\n" % n for n in range(1, 6))  # five records
GENOME = b">chr1\nACGTACGT\n"


def md5(data):
    return hashlib.md5(data).hexdigest()


def packed(data):
    return gzip.compress(data, mtime=0)


def row(path, data, unpack="", records="", text=b""):
    """A line of files.tsv for a file with these bytes at its address"""
    kept = b"".join(text.splitlines(keepends=True)[:4 * int(records)]) if records else b""
    return TAB.join((path, "https://example.org/" + path, str(len(data)), md5(data), unpack, records, md5(kept) if records else ""))


class Planted(unittest.TestCase):
    """A pipeline with a demo, in a folder of the test"""

    def setUp(self):
        self.s = script("setup_demo.py")
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.top = Path(folder.name).resolve()
        self.pipeline, self.kit, self.project = self.top / "Pipeline", self.top / "Pipeline/demo", self.top / "project"
        self.write("Pipeline/config/config.yaml", 'pipeline_folder: "/path/to/Pipeline/"  # Where it is\nassembler: "megahit"\n')
        self.write("Pipeline/config/features.yaml", 'genome: "resources/reference/old.fa.gz"  # FASTA\nhosts:\n  cow: resources/reference/cow.fa.gz\n'
                                                    'databases:\n  kraken2: resources/databases/kraken2\n')
        self.write("Pipeline/config/samples.tsv", "sample_id\tforward_filename\ncow01\treads/cow01_R1.fastq.gz\n")
        self.write("Pipeline/config/profiles/Roihu/config.yaml", 'default-resources:\n    slurm_account: "project_XXXXXXX"  # Yours\n')
        self.write("Pipeline/run_Pipeline.sh", 'projectFolder="/scratch/project_XXXXXXX/my_project"\nexport APPTAINER_TMPDIR="/scratch/tmp"\n'
                                               'export APPTAINER_CACHEDIR="/scratch/tmp"\nsnakemake "$@"\n')
        self.data = {"https://example.org/reads/a_1.fastq.gz": packed(FASTQ), "https://example.org/resources/reference/genome.fa.gz": packed(GENOME)}
        self.write("Pipeline/demo/files.tsv", "# The files of the demo\n" + HEAD + "\n"
                   + row("reads/a_1.fastq.gz", packed(FASTQ), records="2", text=FASTQ) + "\n"
                   + row("resources/reference/genome.fa.gz", packed(GENOME)) + "\n")
        self.write("Pipeline/demo/samples.tsv", "sample_id\tforward_filename\na\treads/a_1.fastq.gz\n")
        self.write("Pipeline/demo/settings.tsv", "file\tkey\tvalue\nfeatures.yaml\tgenome\t\"resources/reference/genome.fa.gz\"\nfeatures.yaml\thosts\t{}\n")
        self.write("Pipeline/demo/README.md", "# Demo\n\n## The data\n\nTwo reads.\n\n## Cite the data\n\nStudy PRJEB0000.\nA paper, https://doi.org/10.1000/x\n\n## More\n\nText.\n")
        self.said = []

    def write(self, path, text):
        path = self.top / path
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(text) if isinstance(text, bytes) else path.write_text(text, encoding="utf-8")
        return path

    def source(self, address):
        """Stands in for the network: what is at an address, in pieces of three bytes"""
        data = self.data[address]
        return (data[n:n + 3] for n in range(0, len(data), 3))

    def set_up(self, **more):
        return self.s.set_up(self.pipeline, self.kit, self.project, source=self.source, say=self.said.append, **more)

    def text(self, path):
        return (self.project / path).read_text(encoding="utf-8")


class Tables(Planted):
    def test_one_demo_is_the_folder_demo(self):
        self.assertEqual(self.s.kit_folder(self.pipeline), self.kit)
        with self.assertRaisesRegex(self.s.Problem, "leave --demo out"):
            self.s.kit_folder(self.pipeline, "dna")

    def test_several_demos_are_folders_in_it(self):
        self.write("Pipeline/demo/dna/files.tsv", HEAD + "\n")
        self.write("Pipeline/demo/rna/files.tsv", HEAD + "\n")
        self.assertEqual(self.s.kit_folder(self.pipeline, "rna"), self.kit / "rna")
        with self.assertRaisesRegex(self.s.Problem, "--demo: dna, rna"):
            self.s.kit_folder(self.pipeline)
        with self.assertRaisesRegex(self.s.Problem, "no demo xyz"):
            self.s.kit_folder(self.pipeline, "xyz")

    def test_a_pipeline_without_a_demo(self):
        (self.kit / "files.tsv").unlink()
        with self.assertRaisesRegex(self.s.Problem, "no demo yet"):
            self.s.kit_folder(self.pipeline)

    def test_a_table_without_comments_and_empty_lines(self):
        path = self.write("t.tsv", "# a comment\n\na\tb\n1\t 2 \n\n3\t\n")
        self.assertEqual(self.s.table(path, ("a", "b")), [{"a": "1", "b": "2"}, {"a": "3", "b": ""}])
        self.assertEqual(self.s.table(self.write("empty.tsv", "# nothing\n"), ("a", "b")), [])

    def test_a_table_with_other_columns_or_a_short_line_stops(self):
        with self.assertRaisesRegex(self.s.Problem, "should be a, c"):
            self.s.table(self.write("t.tsv", "a\tb\n1\t2\n"), ("a", "c"))
        with self.assertRaisesRegex(self.s.Problem, "1 columns, and not 2"):
            self.s.table(self.write("t.tsv", "a\tb\n1\n"), ("a", "b"))

    def test_the_files_of_the_demo(self):
        first, second = self.s.files_of(self.kit)
        self.assertEqual((first["path"], first["records"], first["bytes"]), ("reads/a_1.fastq.gz", 2, len(packed(FASTQ))))
        self.assertEqual(first["records_md5"], md5(b"@r1\nACGT\n+\nIIII\n@r2\nACGT\n+\nIIII\n"))
        self.assertEqual((second["records"], second["unpack"], second["md5"]), (0, "", md5(packed(GENOME))))

    def test_a_wrong_line_in_the_files_stops(self):
        good = ["reads/a.fq.gz", "https://example.org/a", "10", "0" * 32, "", "", ""]
        for column, value, message in [(0, "/scratch/a.fq.gz", "inside of the project"), (0, "reads/../../a", "inside of the project"),
                                       (1, "http://example.org/a", "https:// or ftp://"), (1, "/data/a", "https:// or ftp://"),
                                       (3, "abc", "32 characters"), (4, "unzip", "gunzip or untar"), (2, "1 GB", "whole numbers"),
                                       (5, "many", "whole numbers"), (5, "4", "needs records_md5"), (6, "0" * 32, "needs records_md5")]:
            line = list(good)
            line[column] = value
            self.write("Pipeline/demo/files.tsv", HEAD + "\n" + TAB.join(line) + "\n")
            with self.assertRaisesRegex(self.s.Problem, message, msg=value):
                self.s.files_of(self.kit)
        self.write("Pipeline/demo/files.tsv", HEAD + "\n" + TAB.join(good[:4] + ["gunzip", "4", "0" * 32]) + "\n")
        with self.assertRaisesRegex(self.s.Problem, "no unpack"):
            self.s.files_of(self.kit)

    def test_the_settings_and_what_the_user_gives(self):
        self.assertEqual(self.s.settings_of(self.kit, {}), [("features.yaml", "genome", '"resources/reference/genome.fa.gz"'), ("features.yaml", "hosts", "{}")])
        self.write("Pipeline/demo/settings.tsv", "file\tkey\tvalue\nconfig.yaml\tmetag.project_folder\t\"{metag_project}/\"\n")
        self.assertEqual(self.s.settings_of(self.kit, {"metag_project": "/scratch/m"}), [("config.yaml", "metag.project_folder", '"/scratch/m/"')])
        with self.assertRaisesRegex(self.s.Problem, "--with metag_project="):
            self.s.settings_of(self.kit, {})
        (self.kit / "settings.tsv").unlink()
        self.assertEqual(self.s.settings_of(self.kit, {}), [])

    def test_sizes_for_people(self):
        self.assertEqual([self.s.size(n) for n in (0, 999, 1000, 1500000, 3663670197)], ["0 bytes", "999 bytes", "1.0 kB", "1.5 MB", "3.7 GB"])

    def test_the_citation_is_its_part_of_the_readme(self):
        self.assertEqual(self.s.citation(self.kit), "Study PRJEB0000.\nA paper, https://doi.org/10.1000/x")
        self.write("Pipeline/demo/README.md", "# Demo\n\nNo such part.\n")
        self.assertEqual(self.s.citation(self.kit), "")
        (self.kit / "README.md").unlink()
        self.assertEqual(self.s.citation(self.kit), "")


class Configuration(Planted):
    def test_where_a_comment_starts(self):
        for line, place in [("a: 1  # two", 6), ("a: 1", 4), ("# all", 0), ('a: "x # y"  # z', 12), ("a: 'x # y'", 10), ("a: b#c", 6)]:
            self.assertEqual(self.s.comment_at(line), place, line)

    def test_a_value_changes_and_its_comment_stays(self):
        text = 'genome: "old.fa"  # FASTA\nannotation: ""\n'
        self.assertEqual(self.s.set_value(text, "genome", '"new.fa"'), 'genome: "new.fa"  # FASTA\nannotation: ""\n')
        self.assertEqual(self.s.set_value(text, "annotation", '"a.gtf"'), 'genome: "old.fa"  # FASTA\nannotation: "a.gtf"\n')

    def test_a_value_inside_of_others(self):
        text = "a:\n  genome: 1\nb:\n  genome: 2  # this one\n  \"other\": 3\n"
        self.assertEqual(self.s.set_value(text, "b.genome", "5"), "a:\n  genome: 1\nb:\n  genome: 5  # this one\n  \"other\": 3\n")
        self.assertEqual(self.s.set_value(text, "b.other", "4"), "a:\n  genome: 1\nb:\n  genome: 2  # this one\n  \"other\": 4\n")
        with self.assertRaisesRegex(self.s.Problem, "no setting genome"):
            self.s.set_value(text, "genome", "5")
        with self.assertRaisesRegex(self.s.Problem, "no setting b.genom"):
            self.s.set_value(text, "b.genom", "5")

    def test_what_was_below_a_key_goes(self):
        text = "screen:  # genomes\n  Cow: a.fa\n\n  # the next one\n  Sheep: b.fa\n\n# Then\nreference:\n  genome: c.fa\n"
        self.assertEqual(self.s.set_value(text, "screen", "{PhiX: p.fa}"), "screen: {PhiX: p.fa}  # genomes\n\n# Then\nreference:\n  genome: c.fa\n")
        lists = "accessions:\n- a\n- b\nnext: 1\ndeep:\n  list:\n    - x\n  after: 2\n"
        self.assertEqual(self.s.set_value(lists, "accessions", "[c]"), "accessions: [c]\nnext: 1\ndeep:\n  list:\n    - x\n  after: 2\n")
        self.assertEqual(self.s.set_value(lists, "deep.list", "[]"), "accessions:\n- a\n- b\nnext: 1\ndeep:\n  list: []\n  after: 2\n")

    def test_a_line_of_a_file_is_replaced(self):
        path = self.write("run.sh", "# first\n  projectFolder=\"/old\"\nother=1\n")
        self.assertTrue(self.s.set_line(path, "projectFolder=", 'projectFolder="/new"'))
        self.assertEqual(path.read_text(), "# first\n  projectFolder=\"/new\"\nother=1\n")
        self.assertFalse(self.s.set_line(path, "nothing=", "nothing=1"))

    def test_the_project_folder(self):
        self.project.mkdir()
        self.assertEqual(self.s.make_project(self.pipeline, self.project, "project_1"), "run_Pipeline.sh")
        self.assertEqual(self.text("config/config.yaml").splitlines()[0], f'pipeline_folder: "{self.pipeline}/"')
        self.assertIn("    slurm_account: \"project_1\"\n", self.text("config/profiles/Roihu/config.yaml"))
        self.assertEqual(self.text("run_Pipeline.sh"), f'projectFolder="{self.project}"\nexport APPTAINER_TMPDIR="${{projectFolder}}/tmp/apptainer"\n'
                                                       'export APPTAINER_CACHEDIR="${projectFolder}/tmp/apptainer"\nsnakemake "$@"\n')
        self.assertTrue((self.project / "tmp/apptainer").is_dir())

    def test_the_project_folder_without_an_account_or_a_run_script(self):
        self.project.mkdir()
        self.s.make_project(self.pipeline, self.project)
        self.assertIn("project_XXXXXXX", self.text("config/profiles/Roihu/config.yaml"))
        (self.pipeline / "run_Pipeline.sh").unlink()
        with self.assertRaisesRegex(self.s.Problem, "no run script"):
            self.s.make_project(self.pipeline, self.top / "second")

    def test_the_tables_of_the_demo_go_to_config(self):
        self.write("Pipeline/demo/design.tsv", "sample_id\tgroup\n")
        self.write("Pipeline/demo/.hidden", "x")
        (self.project / "config").mkdir(parents=True)
        self.assertEqual(self.s.take_tables(self.kit, self.project), ["design.tsv", "samples.tsv"])
        self.assertEqual(sorted(p.name for p in (self.project / "config").iterdir()), ["design.tsv", "samples.tsv"])
        self.assertEqual(self.text("config/samples.tsv"), "sample_id\tforward_filename\na\treads/a_1.fastq.gz\n")

    def test_the_settings_are_written(self):
        self.project.mkdir()
        self.s.make_project(self.pipeline, self.project)
        self.s.apply_settings(self.project, [("features.yaml", "genome", '"g.fa"'), ("config.yaml", "assembler", '"metaspades"')])
        self.assertEqual(self.text("config/features.yaml").splitlines()[0], 'genome: "g.fa"  # FASTA')
        self.assertIn('assembler: "metaspades"\n', self.text("config/config.yaml"))
        with self.assertRaisesRegex(self.s.Problem, "config/features.yaml has no setting genom, which the demo wants to change"):
            self.s.apply_settings(self.project, [("features.yaml", "genom", "1")])
        with self.assertRaisesRegex(self.s.Problem, "config/design.yaml, which this pipeline doesn't have"):
            self.s.apply_settings(self.project, [("design.yaml", "a", "1")])

    def test_databases_are_linked_and_the_demos_files_stay_out_of_them(self):
        for path in ("shared/databases/kraken2/hash.k2d", "shared/reference/cow.fa.gz", "shared/reference/genome.fa.gz", "shared/readme.txt"):
            self.write(path, "x")
        target = self.project / "resources"
        self.s.link_resources(self.top / "shared", target, [Path("reference/genome.fa.gz")])
        self.assertTrue((target / "databases").is_symlink() and (target / "readme.txt").is_symlink())
        self.assertEqual(os.readlink(str(target / "databases")), str(self.top / "shared/databases"))
        self.assertTrue((target / "reference").is_dir() and not (target / "reference").is_symlink())
        self.assertTrue((target / "reference/cow.fa.gz").is_symlink())
        self.assertFalse((target / "reference/genome.fa.gz").exists())  # the demo brings its own
        self.s.link_resources(self.top / "shared", target, [Path("reference/genome.fa.gz")])  # a second time changes nothing

    def test_paths_in_a_configuration(self):
        text = ('genome: "resources/reference/genome.fa.gz"  # not/this one\nurl: https://example.org/a/b\nsex: "X,Y"\n'
                "list: [resources/a.fa, 'resources/b.fa']\n- resources/databases/k2\nabsolute: /scratch/project-1/x\nagain: resources/a.fa\n"
                "dram: resources/databases/dram/2024/\nboth: ['resources/c/', resources/d/]\n")
        self.assertEqual(self.s.paths_in(text), ["resources/reference/genome.fa.gz", "resources/a.fa", "resources/b.fa", "resources/databases/k2",
                                                 "resources/databases/dram/2024", "resources/c", "resources/d"])

    def test_what_is_missing(self):
        self.project.mkdir()
        self.s.make_project(self.pipeline, self.project)
        files = self.s.files_of(self.kit)
        self.assertEqual(self.s.missing(self.project, files), ["reads/a_1.fastq.gz", "resources/reference/genome.fa.gz", "resources/reference/old.fa.gz",
                                                               "resources/reference/cow.fa.gz", "resources/databases/kraken2"])
        for path in ("reads/a_1.fastq.gz", "resources/reference/cow.fa.gz.bwt", "resources/databases/kraken2/hash.k2d"):
            self.write("project/" + path, "x")
        self.assertEqual(self.s.missing(self.project, files), ["resources/reference/genome.fa.gz", "resources/reference/old.fa.gz"])


class Downloads(Planted):
    def one(self, **values):
        return dict({"path": "f", "address": "a", "bytes": 0, "md5": "", "unpack": "", "records": 0, "records_md5": ""}, **values)

    def test_what_is_at_an_address(self):
        (self.top / "www").mkdir()
        self.write("www/file.bin", b"0123456789")
        class Quiet(http.server.SimpleHTTPRequestHandler):
            def log_message(self, *arguments):
                pass

        handler = functools.partial(Quiet, directory=str(self.top / "www"))
        server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), handler)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        self.addCleanup(server.server_close)
        self.addCleanup(server.shutdown)
        self.s.CHUNK = 4
        self.assertEqual(list(self.s.chunks_of(f"http://127.0.0.1:{server.server_port}/file.bin")), [b"0123", b"4567", b"89"])
        with self.assertRaises(OSError):
            list(self.s.chunks_of(f"http://127.0.0.1:{server.server_port}/nothing"))
        # This server knows no ranges and sends all of it, and only what is wanted comes on
        self.assertEqual(b"".join(self.s.chunks_of(f"http://127.0.0.1:{server.server_port}/file.bin", 6)), b"6789")

    def serve(self, answer):
        """The address of a server that answers with this function of the handler"""
        class Handler(http.server.BaseHTTPRequestHandler):
            do_GET = answer

            def log_message(self, *arguments):
                pass

        server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        self.addCleanup(server.server_close)
        self.addCleanup(server.shutdown)
        return f"http://127.0.0.1:{server.server_port}/file.bin"

    def test_only_the_rest_of_a_file_is_asked_for(self):
        asked = []

        def answer(handler):
            asked.append(handler.headers.get("Range"))
            start = int(asked[-1][6:-1])
            handler.send_response(206 if start < 10 else 416)
            handler.send_header("Content-Length", str(max(0, 10 - start)))
            handler.end_headers()
            handler.wfile.write(b"0123456789"[start:])

        address = self.serve(answer)
        self.assertEqual(b"".join(self.s.chunks_of(address, 7)), b"789")
        self.assertEqual(list(self.s.chunks_of(address, 10)), [])  # everything was here already
        self.assertEqual(asked, ["bytes=7-", "bytes=10-"])

    def test_an_answer_that_ends_too_early_is_an_error(self):
        def answer(handler):
            handler.send_response(200)
            handler.send_header("Content-Length", "10")
            handler.end_headers()
            handler.wfile.write(b"0123")

        came = []
        with self.assertRaisesRegex(OSError, "ended after 4 bytes of 10 bytes|IncompleteRead"):
            for chunk in self.s.chunks_of(self.serve(answer)):
                came.append(chunk)

    def test_a_broken_download_goes_on_where_it_stopped(self):
        text = b"".join(b">chr%d\n%s\n" % (n, md5(b"%d" % n).encode()) for n in range(20))
        data, starts = packed(text), []

        def source(address, start=0):
            starts.append(start)
            yield data[start:start + 20]
            if len(starts) < 3:
                raise OSError("connection reset")
            yield data[start + 20:]

        for check in (md5(data), "size", "changes"):
            del starts[:]
            row = self.one(path=f"resources/{check}.fa", bytes=len(data), md5=check, unpack="gunzip")
            self.assertEqual(self.s.download([row], self.project, source, self.said.append, wait=0), 0)
            self.assertEqual(starts, [0, 20, 40])
            self.assertEqual((self.project / f"resources/{check}.fa").read_bytes(), text)
        self.assertIn("            goes on after 20 bytes", self.said)
        self.assertEqual(sorted(p.suffix for p in (self.project / "resources").iterdir()), [".fa"] * 3)

    def test_a_file_that_changes_at_its_address_may_have_another_size(self):
        self.data["a"] = packed(GENOME)
        self.s.fetch(self.one(path="tax.gz", bytes=5, md5="changes"), self.project, self.source, self.said.append)
        with self.assertRaisesRegex(self.s.Problem, "bytes came, and not 5"):
            self.s.fetch(self.one(path="other.gz", bytes=5, md5="size"), self.project, self.source, self.said.append)
        self.data["a"] = packed(GENOME)[:-6]
        with self.assertRaisesRegex(self.s.Problem, "in the middle of the compressed data"):  # nothing is unpacked, but looked through
            self.s.fetch(self.one(path="cut.gz", bytes=5, md5="changes"), self.project, self.source, self.said.append)
        self.assertEqual([p.name for p in self.project.iterdir()], ["tax.gz"])

    def test_two_programs_do_not_load_the_same_file(self):
        path = self.write("project/genome.fa.gz.part", b"")
        with open(str(path), "ab") as first, open(str(path), "ab") as second:
            self.assertTrue(self.s.only_one(first))
            self.assertFalse(self.s.only_one(second))
            self.data["a"] = packed(GENOME)
            with self.assertRaisesRegex(self.s.Problem, "somebody else is loading genome.fa.gz"):
                self.s.fetch(self.one(path="genome.fa.gz", bytes=1), self.project, self.source, self.said.append)
        self.assertTrue(path.exists())  # it belongs to the other one

    def test_an_archive_that_has_its_folder_in_it(self):
        data = self.archive([("checkm2/db/a.dmnd", b"x"), ("other.txt", b"y")])
        self.data["a"] = data
        self.s.fetch(self.one(path="resources/checkm2", bytes=len(data), md5="size", unpack="folder"), self.project, self.source, self.said.append)
        self.assertEqual((self.project / "resources/checkm2/db/a.dmnd").read_bytes(), b"x")
        with self.assertRaisesRegex(self.s.Problem, "no folder gtdbtk in it"):
            self.s.fetch(self.one(path="resources/gtdbtk", bytes=len(data), md5="size", unpack="folder"), self.project, self.source, self.said.append)
        self.assertEqual([p.name for p in (self.project / "resources").iterdir()], ["checkm2"])

    def test_gzipped_text_also_of_several_files_in_one(self):
        both = packed(b"one\n") + packed(b"two\n")
        self.assertEqual(b"".join(self.s.unpacked([both])), b"one\ntwo\n")
        self.assertEqual(b"".join(self.s.unpacked(both[n:n + 1] for n in range(len(both)))), b"one\ntwo\n")
        self.assertEqual(list(self.s.unpacked([])), [])

    def test_gzipped_text_that_is_cut_off_stops(self):
        with self.assertRaisesRegex(self.s.Problem, "in the middle"):
            list(self.s.unpacked([packed(b"one\n" * 50)[:-9]]))

    def test_the_first_lines_of_pieces(self):
        pieces = [b"a\nb", b"b\nc\n", b"d\ne\n"]
        self.assertEqual(b"".join(self.s.first_lines(pieces, 2)), b"a\nbb\n")
        self.assertEqual(b"".join(self.s.first_lines(pieces, 3)), b"a\nbb\nc\n")
        self.assertEqual(b"".join(self.s.first_lines(pieces, 5)), b"a\nbb\nc\nd\ne\n")
        self.assertEqual(b"".join(self.s.first_lines(pieces, 0)), b"")
        with self.assertRaisesRegex(self.s.Problem, "has 1 records, and not the 2"):
            list(self.s.first_lines(pieces, 8))

    def test_a_whole_file_comes_as_it_is(self):
        files = self.s.files_of(self.kit)
        self.s.fetch(files[1], self.project, self.source, self.said.append)
        self.assertEqual((self.project / "resources/reference/genome.fa.gz").read_bytes(), packed(GENOME))
        self.assertEqual(self.said, ["  ok        resources/reference/genome.fa.gz"])

    def test_a_long_download_says_how_far_it_is(self):
        self.s.NOTE = 20
        self.s.fetch(self.s.files_of(self.kit)[1], self.project, self.source, self.said.append)
        size = len(packed(GENOME))
        self.assertEqual(self.said, [f"            {n} bytes of it are here" for n in range(20, size + 1, 20)] + ["  ok        resources/reference/genome.fa.gz"])

    def test_only_the_first_records_are_kept(self):
        self.s.fetch(self.s.files_of(self.kit)[0], self.project, self.source, self.said.append)
        self.assertEqual(gzip.decompress((self.project / "reads/a_1.fastq.gz").read_bytes()), b"@r1\nACGT\n+\nIIII\n@r2\nACGT\n+\nIIII\n")

    def test_the_download_stops_after_the_records(self):
        asked = []

        def source(address):
            for piece in self.source(address):
                asked.append(piece)
                yield piece

        self.data["https://example.org/reads/a_1.fastq.gz"] = packed(FASTQ) + packed(os.urandom(3000))
        self.s.fetch(self.s.files_of(self.kit)[0], self.project, source, self.said.append)
        self.assertLess(sum(map(len, asked)), len(packed(FASTQ)) + 100)

    def test_a_file_that_isnt_the_expected_one_gets_no_name(self):
        files = self.s.files_of(self.kit)
        self.data["https://example.org/resources/reference/genome.fa.gz"] = packed(b">chr1\nTTTT\n")
        with self.assertRaisesRegex(self.s.Problem, "bytes with the md5 .* came, and not"):
            self.s.fetch(files[1], self.project, self.source, self.said.append)
        self.data["https://example.org/reads/a_1.fastq.gz"] = packed(FASTQ.replace(b"@r2", b"@x2"))
        with self.assertRaisesRegex(self.s.Problem, "the first 2 records have the md5"):
            self.s.fetch(files[0], self.project, self.source, self.said.append)
        self.assertEqual([p for p in self.project.rglob("*") if p.is_file()], [])

    def test_a_file_can_be_unpacked(self):
        data = packed(GENOME)
        self.data["a"] = data
        self.s.fetch(self.one(path="resources/genome.fa", bytes=len(data), md5=md5(data), unpack="gunzip"), self.project, self.source, self.said.append)
        self.assertEqual((self.project / "resources/genome.fa").read_bytes(), GENOME)
        self.data["a"] = data[:-1] + b"x"
        for check, message in ((md5(data), "bytes with the md5"), ("size", "the compressed data are damaged"), ("changes", "the compressed data are damaged")):
            with self.assertRaisesRegex(self.s.Problem, message):
                self.s.fetch(self.one(path="resources/other.fa", bytes=len(data), md5=check, unpack="gunzip"), self.project, self.source, self.said.append)
        self.assertEqual(sorted(p.name for p in (self.project / "resources").iterdir()), ["genome.fa"])

    def test_a_file_or_a_folder_goes_away(self):
        self.write("a/b/c.txt", "x")
        self.write("d.txt", "x")
        os.symlink(str(self.top / "a"), str(self.top / "link"))
        for name in ("link", "a", "d.txt", "never_there"):
            self.s.remove(self.top / name)
        self.assertEqual(sorted(p.name for p in self.top.iterdir()), ["Pipeline"])

    def archive(self, members):
        buffer = io.BytesIO()
        with tarfile.open(fileobj=buffer, mode="w:gz") as tar:
            for name, content in members:
                info = tarfile.TarInfo(name)
                if content is None:
                    info.type, info.linkname = tarfile.SYMTYPE, "/etc/passwd"
                    tar.addfile(info)
                else:
                    info.size = len(content)
                    tar.addfile(info, io.BytesIO(content))
        return buffer.getvalue()

    def test_an_archive_becomes_a_folder(self):
        data = self.archive([("silva/tax.txt", b"taxa"), ("readme", b"r")])
        self.data["a"] = data
        self.s.fetch(self.one(path="resources/databases/silva", bytes=len(data), md5=md5(data), unpack="untar"), self.project, self.source, self.said.append)
        self.assertEqual((self.project / "resources/databases/silva/silva/tax.txt").read_bytes(), b"taxa")
        self.assertEqual(sorted(p.name for p in (self.project / "resources/databases").iterdir()), ["silva"])

    def test_an_archive_may_not_write_outside_of_its_folder(self):
        for members in ([("../out.txt", b"x")], [("/tmp/out.txt", b"x")], [("link", None)]):
            path = self.write("a.tar.gz", self.archive(members))
            with self.assertRaisesRegex(self.s.Problem, "points out of its folder"):
                self.s.unpack_archive(path, self.top / "unpacked")
            self.assertFalse((self.top / "unpacked").exists())
        self.s.unpack_archive(self.write("a.tar.gz", self.archive([("in/a.txt", b"x")])), self.top / "unpacked")
        self.assertEqual((self.top / "unpacked/in/a.txt").read_bytes(), b"x")

    def test_all_files_and_only_the_missing_ones(self):
        files = self.s.files_of(self.kit)
        self.write("project/reads/a_1.fastq.gz", "is here")
        self.assertEqual(self.s.download(files, self.project, self.source, self.said.append, wait=0), 0)
        self.assertEqual((self.project / "reads/a_1.fastq.gz").read_text(), "is here")
        self.assertTrue((self.project / "resources/reference/genome.fa.gz").is_file())
        self.assertEqual(self.said[0], "  is there  reads/a_1.fastq.gz")
        self.assertRegex(self.said[1], r"^  loading   resources/reference/genome.fa.gz: \d+ bytes from https://example.org/resources/reference/genome.fa.gz$")

    def test_a_download_is_tried_again_and_then_counted_as_failed(self):
        files, calls = self.s.files_of(self.kit), []

        def flaky(address):
            calls.append(address)
            if len(calls) < 3:
                raise OSError("connection reset")
            return self.source(address)

        pauses, sleep = [], self.s.time.sleep
        self.s.time.sleep = pauses.append
        try:
            self.assertEqual(self.s.download(files[1:], self.project, flaky, self.said.append, wait=7), 0)
        finally:
            self.s.time.sleep = sleep
        self.assertEqual((len(calls), pauses), (3, [7, 14]))  # the pause grows, as a server that refuses needs time
        self.assertIn("  attempt 2 of 5 failed: connection reset", self.said)
        self.data["https://example.org/reads/a_1.fastq.gz"] = packed(FASTQ[:16])
        self.assertEqual(self.s.download(files, self.project, self.source, self.said.append, wait=0), 1)
        self.assertIn("  attempt 5 of 5 failed: has 1 records, and not the 2 that the demo takes", self.said)
        self.assertIn("  loading   reads/a_1.fastq.gz: the first 2 records of %d bytes from https://example.org/reads/a_1.fastq.gz" % len(packed(FASTQ)), self.said)


class Runs(Planted):
    """runs.tsv and databases.tsv"""
    def setUp(self):
        super().setUp()
        self.write("Pipeline/demo/runs.tsv", "name\ttargets\ttext\ncore\treads assemble\tWithout Kraken 2\nall\tall\tEverything\n")
        self.database = self.archive([("kraken2/hash.k2d", b"hash")])
        self.data["https://example.org/kraken2.tar.gz"] = self.database
        self.table_of(("resources/databases/kraken2", "https://example.org/kraken2.tar.gz", str(len(self.database)), "size", "folder", "all"))

    archive = Downloads.archive

    def table_of(self, *lines):
        self.write("Pipeline/demo/databases.tsv", TAB.join(self.s.DATABASES) + "\n" + "".join(TAB.join(line) + "\n" for line in lines))

    def test_the_runs(self):
        self.assertEqual([r["name"] for r in self.s.runs_of(self.kit)], ["core", "all"])
        self.assertEqual(self.s.run_of(self.kit)["targets"], "reads assemble")
        self.assertEqual(self.s.run_of(self.kit, "all")["text"], "Everything")
        with self.assertRaisesRegex(self.s.Problem, "no run none. There are: core, all"):
            self.s.run_of(self.kit, "none")
        for line in ("Core\tall\tText", "core\tall; rm\tText", "core\tall\t"):
            self.write("Pipeline/demo/runs.tsv", "name\ttargets\ttext\n" + line + "\n")
            with self.assertRaisesRegex(self.s.Problem, "a run needs a name"):
                self.s.runs_of(self.kit)
        (self.kit / "runs.tsv").unlink()
        self.assertEqual((self.s.runs_of(self.kit), self.s.run_of(self.kit)), ([], None))
        with self.assertRaisesRegex(self.s.Problem, "has no runs.tsv"):
            self.s.run_of(self.kit, "all")

    def test_the_databases_of_a_run(self):
        self.assertEqual([r["path"] for r in self.s.databases_of(self.kit)], ["resources/databases/kraken2"])
        self.assertEqual((self.s.databases_of(self.kit, "core"), len(self.s.databases_of(self.kit, "all"))), ([], 1))

    def test_a_wrong_line_in_the_databases_stops(self):
        good = ["resources/databases/k", "https://example.org/a", "10", "size", "", "all"]
        for column, value, message in [(0, "databases/k", "in resources/"), (0, "resources", "in resources/"), (0, "resources/../k", "in resources/"),
                                       (1, "http://example.org", "https://"), (2, "1 GB", "whole number"), (3, "none", "md5 is"),
                                       (4, "unzip", "unpack is"), (5, "", "name runs"), (5, "all most", "most is none")]:
            line = list(good)
            line[column] = value
            self.table_of(line)
            with self.assertRaisesRegex(self.s.Problem, message, msg=value):
                self.s.databases_of(self.kit)

    def test_a_run_only_misses_its_own_databases(self):
        self.assertEqual(self.set_up(run="core"), 0)
        self.assertEqual(self.set_up(run="all"), 1)
        self.assertIn("  resources/databases/kraken2", self.said)
        self.assertIn("With --databases, this script downloads the databases too. --list says how large they are.", self.said)
        self.assertIn("bash run_Pipeline.sh all -n", self.said[-1])

    def test_databases_come_into_the_project(self):
        self.assertEqual(self.set_up(run="all", databases=True), 0)
        self.assertEqual(self.text("resources/databases/kraken2/hash.k2d"), "hash")
        self.assertEqual(self.set_up(run="all", databases=True), 0)
        self.assertEqual(sum("loading   resources/databases/kraken2" in line for line in self.said), 1)

    def test_databases_come_into_the_shared_folder_and_are_linked(self):
        shared = self.top / "new/shared"
        self.assertEqual(self.set_up(run="all", databases=True, resources=str(shared)), 0)
        self.assertEqual((shared / "databases/kraken2/hash.k2d").read_text(), "hash")
        self.assertEqual(self.text("resources/databases/kraken2/hash.k2d"), "hash")
        self.assertFalse((shared / "reference").exists())  # the genome of the demo stays in the project
        second = self.top / "second"
        self.assertEqual(self.s.set_up(self.pipeline, self.kit, second, source=self.source, say=self.said.append, run="all", databases=True, resources=str(shared)), 0)
        self.assertEqual(sum("loading   databases/kraken2" in line for line in self.said), 1)

    def test_half_a_database_does_not_count(self):
        self.data["https://example.org/kraken2.tar.gz"] = self.database[:-30]
        self.s.TRIES = 1
        self.assertEqual(self.set_up(run="all", databases=True), 2)
        self.write("project/resources/databases/kraken2.part", "x")
        self.assertFalse(self.s.is_there(self.project, "resources/databases/kraken2"))
        self.assertEqual(self.s.missing(self.project, [], self.s.databases_of(self.kit, "all")), ["resources/databases/kraken2"])

    def test_a_path_in_the_shared_folder(self):
        self.assertEqual(self.s.below_resources("resources/databases/kraken2"), "databases/kraken2")

    def test_what_a_program_reads(self):
        self.write("Pipeline/demo/settings.tsv", "file\tkey\tvalue\nconfig.yaml\tassembler\t\"{metag_project}\"\n")
        self.write("shared/databases/kraken2/hash.k2d", "x")
        found = self.s.all_about(self.pipeline, str(self.project / "deep/er"), str(self.top / "shared"))
        self.assertGreater(min(found["free"].values()), 0)
        demo, = found["demos"]
        self.assertEqual((demo["name"], demo["title"], demo["text"], demo["files"], demo["cut"], demo["asks"]), ("", "Demo", "Two reads.", 2, True, ["metag_project"]))
        self.assertEqual([(r["name"], [d["there"] for d in r["databases"]]) for r in demo["runs"]], [("core", []), ("all", [True])])
        self.assertFalse(self.s.about(self.kit)["runs"][1]["databases"][0]["there"])
        self.assertEqual(self.s.all_about(self.pipeline)["free"], {"project": None, "resources": None})

    def test_the_list_names_the_runs(self):
        self.s.show(self.kit, self.s.files_of(self.kit), self.said.append)
        self.assertIn("  --run core: Without Kraken 2\n      reads assemble", self.said)
        self.assertIn(f"      Databases, with --databases: {len(self.database)} bytes, resources/databases/kraken2", self.said)

    def test_the_json_from_the_command_line(self):
        self.s.PIPELINE, out = self.pipeline, io.StringIO()
        with contextlib.redirect_stdout(out):
            self.assertEqual(self.s.main(["--list", "--json"]), 0)
        self.assertEqual(json.loads(out.getvalue())["demos"][0]["cite"], "Study PRJEB0000.\nA paper, https://doi.org/10.1000/x")


class Steps(Planted):
    def test_the_list_of_what_would_come(self):
        self.s.show(self.kit, self.s.files_of(self.kit), self.said.append)
        text = "\n".join(self.said)
        self.assertIn("  reads/a_1.fastq.gz\n      %d bytes, the first 2 records, from https://example.org/reads/a_1.fastq.gz" % len(packed(FASTQ)), text)
        self.assertIn("as it is, from https://example.org/resources/reference/genome.fa.gz", text)
        self.assertIn("2 files, %d bytes at their addresses." % (len(packed(FASTQ)) + len(packed(GENOME))), text)
        self.assertIn("Cite the data:\n\nStudy PRJEB0000.\nA paper, https://doi.org/10.1000/x", text)

    def test_a_demo_on_another_project_brings_no_files(self):
        self.write("Pipeline/demo/files.tsv", HEAD + "\n")
        self.write("Pipeline/demo/settings.tsv", "file\tkey\tvalue\nfeatures.yaml\tgenome\t\"{other}/genome.fa.gz\"\n")
        (self.kit / "samples.tsv").unlink()
        self.s.show(self.kit, self.s.files_of(self.kit), self.said.append)
        self.assertEqual(self.said[1], "  It brings no files: it works on a project that is there already. README.md of the demo says which one.")
        self.assertFalse(any("0 files" in line for line in self.said))
        del self.said[:]
        self.assertEqual(self.set_up(given={"other": "/data/first"}), 2)
        text = "\n".join(self.said)
        self.assertIn("Not there:\n  resources/reference/cow.fa.gz   (not a part of the demo: see docs/02-Installation.md)\n  resources/databases/kraken2", text)
        self.assertIn("From the demo:  no tables, and 1 settings", text)
        self.assertNotIn("The files of the demo", text)
        self.assertIn('genome: "/data/first/genome.fa.gz"  # FASTA', self.text("config/features.yaml"))
        self.assertEqual(self.text("config/samples.tsv"), "sample_id\tforward_filename\ncow01\treads/cow01_R1.fastq.gz\n")

    def test_a_whole_set_up(self):
        left = self.set_up(account="project_1")
        self.assertEqual(left, 1)  # the Kraken2 database, which no demo brings
        self.assertEqual(self.text("config/samples.tsv"), "sample_id\tforward_filename\na\treads/a_1.fastq.gz\n")
        self.assertEqual(self.text("config/features.yaml"), 'genome: "resources/reference/genome.fa.gz"  # FASTA\nhosts: {}\ndatabases:\n  kraken2: resources/databases/kraken2\n')
        self.assertEqual(self.text("DEMO.md"), (self.kit / "README.md").read_text())
        self.assertEqual(gzip.decompress((self.project / "resources/reference/genome.fa.gz").read_bytes()), GENOME)
        text = "\n".join(self.said)
        self.assertIn("config/samples.tsv, and 2 settings", text)
        self.assertIn("Not there:\n  resources/databases/kraken2   (not a part of the demo: see docs/02-Installation.md)", text)
        self.assertIn("Cite the data:\n\nStudy PRJEB0000.", text)
        self.assertIn(f"  cd {self.project}\n  bash run_Pipeline.sh -n", text)
        self.assertNotIn("Set slurm_account", text)

    def test_a_second_call_only_loads_what_is_missing(self):
        self.data["https://example.org/reads/a_1.fastq.gz"] = b"broken"
        self.s.TRIES = 1
        self.assertEqual(self.set_up(), 3)  # the file that failed, once as failed and once as missing, and the database
        self.assertIn("Set slurm_account in config/profiles/<cluster>/config.yaml, or give --account the next time.", self.said)
        self.write("project/config/samples.tsv", "changed by the user\n")
        self.data["https://example.org/reads/a_1.fastq.gz"] = packed(FASTQ)
        self.assertEqual(self.set_up(), 1)
        self.assertEqual(self.text("config/samples.tsv"), "changed by the user\n")
        self.assertTrue((self.project / "reads/a_1.fastq.gz").is_file())

    def test_a_folder_of_somebody_else_stays_as_it_is(self):
        self.write("project/config/config.yaml", "mine\n")
        with self.assertRaisesRegex(self.s.Problem, "has a config/ already"):
            self.set_up()
        self.assertEqual(self.text("config/config.yaml"), "mine\n")

    def test_a_mistake_in_the_demo_stops_before_anything_is_made(self):
        self.write("Pipeline/demo/settings.tsv", "file\tkey\tvalue\nconfig.yaml\tfolder\t{other}\n")
        with self.assertRaisesRegex(self.s.Problem, "--with other="):
            self.set_up()
        self.assertFalse(self.project.exists())

    def test_without_downloads_and_with_databases_that_are_there(self):
        self.write("shared/databases/kraken2/hash.k2d", "x")
        self.assertEqual(self.set_up(load=False, resources=str(self.top / "shared")), 2)
        self.assertTrue((self.project / "resources/databases").is_symlink())
        self.assertIn("\nNot there:", self.said)
        self.assertIn("  reads/a_1.fastq.gz", self.said)
        with self.assertRaisesRegex(self.s.Problem, "no folder"):
            self.s.set_up(self.pipeline, self.kit, self.top / "other", resources=str(self.top / "nothing"), say=self.said.append)

    def test_from_the_command_line(self):
        self.s.PIPELINE = self.pipeline
        out, err = io.StringIO(), io.StringIO()
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            self.assertEqual(self.s.main(["--list"]), 0)
            self.assertEqual(self.s.main(["--project", str(self.project), "--no-download", "--account", "project_1"]), 1)
            self.assertEqual(self.s.main(["--list", "--demo", "none"]), 2)
            with self.assertRaises(SystemExit):
                self.s.main([])
        self.assertIn("2 files,", out.getvalue())
        self.assertIn('slurm_account: "project_1"', self.text("config/profiles/Roihu/config.yaml"))
        self.assertIn("ERROR: There is no demo none.", err.getvalue())

    def test_what_is_said_comes_at_once(self):
        class Stream(io.StringIO):
            flushed = 0

            def flush(self):
                self.flushed += 1

        out = Stream()
        with contextlib.redirect_stdout(out):
            self.s.tell("a line")
        self.assertEqual((out.getvalue(), out.flushed), ("a line\n", 1))


class OwnDemo(unittest.TestCase):
    """The demo of this pipeline: demo/, or the folders in it"""

    def setUp(self):
        self.s = script("setup_demo.py")
        demo = ROOT / "demo"
        self.kits = [demo] if (demo / "files.tsv").is_file() else sorted(p for p in demo.glob("*") if (p / "files.tsv").is_file())
        self.assertTrue(self.kits, "demo/files.tsv is missing: every pipeline has a demo")

    def given(self, kit):
        """Something for every name that the settings ask for"""
        path = kit / "settings.tsv"
        return {name: "/somewhere" for name in re.findall(r"\{(\w+)\}", path.read_text(encoding="utf-8"))} if path.is_file() else {}

    def test_a_project_can_be_set_up_with_it(self):
        for kit in self.kits:
            with self.subTest(kit=kit.name), tempfile.TemporaryDirectory() as folder:
                said = []
                self.s.set_up(ROOT, kit, Path(folder) / "project", given=self.given(kit), load=False, say=said.append)
                self.assertTrue((Path(folder) / "project/DEMO.md").is_file())

    def test_the_sample_sheet_names_only_files_of_the_demo(self):
        for kit in self.kits:
            with self.subTest(kit=kit.name):
                paths = [row["path"] for row in self.s.files_of(kit)]
                sheet = (kit / "samples.tsv").read_text(encoding="utf-8").splitlines() if (kit / "samples.tsv").is_file() else []
                for line in sheet[1:]:
                    for value in line.split(TAB):
                        if "/" in value and not value.startswith("/"):
                            self.assertTrue(any(p == value or p.startswith(value.rstrip("/") + "/") for p in paths), f"{value} isn't in files.tsv")

    def test_every_file_has_one_place_and_is_named_once(self):
        for kit in self.kits:
            with self.subTest(kit=kit.name):
                files = self.s.files_of(kit)
                self.assertTrue(files or self.given(kit), "files.tsv is empty, and settings.tsv asks for no other project with {name} to work on")
                paths = [row["path"] for row in files]
                self.assertEqual(sorted(set(paths)), sorted(paths))
                for row in files:
                    if row["records"]:
                        self.assertTrue(row["path"].endswith(".gz"), f"{row['path']}: the first records are written with gzip")

    def test_the_runs_and_their_databases(self):
        for kit in self.kits:
            with self.subTest(kit=kit.name):
                self.assertTrue(self.s.runs_of(kit), "runs.tsv is missing: it says what to run with the demo")
                rows = self.s.databases_of(kit)
                self.assertEqual(len({row["path"] for row in rows}), len(rows))
                self.assertFalse({row["path"] for row in rows} & {row["path"] for row in self.s.files_of(kit)})

    def test_the_data_are_cited(self):
        for kit in self.kits:
            with self.subTest(kit=kit.name):
                cite = self.s.citation(kit)
                self.assertRegex(cite, r"\b(PRJ[EDN][A-Z]\d+|[ESD]RP\d+)\b", "the study accession is missing under 'Cite the data'")
                self.assertRegex(cite, r"https://doi\.org/10\.\d+/\S+", "the DOI of the paper is missing under 'Cite the data'")

    def test_the_script_runs_as_a_program(self):
        code, out, err = call("setup_demo.py", "--list", *(["--demo", self.kits[0].name] if self.kits[0].name != "demo" else []))
        self.assertEqual((code, err), (0, ""))
        self.assertIn("Cite the data:", out)
