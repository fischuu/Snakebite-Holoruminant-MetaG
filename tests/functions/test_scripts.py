"""The Python scripts of this pipeline"""
import gzip
import io
import tempfile
import unittest
from pathlib import Path

from pipeline import call, script

FASTA = ">NODE_1_length_6 extra words\nACG\nTTT\n>NODE_2\nGGG\n>NODE_3\n"


class Scripts(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = Path(folder.name)

    def file(self, name, text):
        (self.folder / name).write_text(text)
        return self.folder / name


class ContigIds(Scripts):
    def test_numbers_follow_the_order_and_sequences_are_one_line(self):
        self.assertEqual("".join(script("contig_ids.py").renamed_records(io.StringIO(FASTA), "a1")),
                         ">a1:bin_NA@contig_00000001\nACGTTT\n>a1:bin_NA@contig_00000002\nGGG\n>a1:bin_NA@contig_00000003\n\n")

    def test_an_empty_assembly(self):
        self.assertEqual(call("contig_ids.py", "a1", self.file("empty.fa", "")), (0, "", ""))

    def test_as_the_rule_calls_it(self):
        code, out, _ = call("contig_ids.py", "a1", self.file("c.fa", FASTA))
        self.assertEqual((code, out.count(">a1:bin_NA@contig_")), (0, 3))


class FourCac(Scripts):
    def setUp(self):
        super().setUp()
        self.s = script("fourcac_to_contig_ids.py")
        self.contigs = self.file("contigs.fasta", FASTA)
        self.scores = self.file("scores.tsv", "name\tviral\teuk\nNODE_2\t0.1\t0.9\nNODE_1_length_6\t0.8\t0.2\nNODE_3\t0\t1\n")
        self.classes = self.file("classes.csv", "NODE_1_length_6,virus\nNODE_2,eukaryote\n\nNODE_3,uncertain\n")

    def run_it(self):
        return call("fourcac_to_contig_ids.py", "--contigs", self.contigs, "--scores", self.scores, "--classification", self.classes,
                    "--assembly-id", "a1", "--output", self.folder / "out.tsv")

    def test_the_numbering_is_the_one_of_contig_ids(self):
        """Both scripts number the same contigs, and every id of the pipeline depends on that they agree"""
        ids = self.s.read_contig_order(self.contigs, "a1")
        renamed = script("contig_ids.py").renamed_records(io.StringIO(FASTA), "a1")
        self.assertEqual(list(ids.values()), [record.split("\n")[0][1:] for record in renamed])
        self.assertEqual(list(ids), ["NODE_1_length_6", "NODE_2", "NODE_3"])

    def test_tables(self):
        self.assertEqual(self.s.read_scores(self.scores)[0], ["viral", "euk"])
        self.assertEqual(self.s.read_scores(self.scores)[1]["NODE_2"], ["0.1", "0.9"])
        self.assertEqual(self.s.read_classes(self.classes), {"NODE_1_length_6": "virus", "NODE_2": "eukaryote", "NODE_3": "uncertain"})

    def test_the_joined_table(self):
        self.assertEqual(self.run_it()[0], 0)
        self.assertEqual((self.folder / "out.tsv").read_text().splitlines()[:3],
                         ["contig_id\tnode_id\tclass\tviral\teuk", "a1:bin_NA@contig_00000001\tNODE_1_length_6\tvirus\t0.8\t0.2",
                          "a1:bin_NA@contig_00000002\tNODE_2\teukaryote\t0.1\t0.9"])

    def test_a_contig_without_a_class_stops_it(self):
        self.classes = self.file("classes.csv", "NODE_1_length_6,virus\nNODE_2,eukaryote\nNODE_9,virus\n")
        code, _, err = self.run_it()
        self.assertEqual(code, 1)
        self.assertIn("4CAC classes don't match contigs.fasta: 1 contigs missing, 1 unknown names", err)


class BinnedContigs(Scripts):
    REFINED = "binnew\tcontig\nout/magscot_cleanbin_000001\ta1:bin_NA@contig_00000002\nmagscot_cleanbin_000002\ta1:bin_NA@contig_00000003\n"
    CONTIGS = ">a1:bin_NA@contig_00000001\nAAA\n>a1:bin_NA@contig_00000002 x\nCCC\nC\n>a1:bin_NA@contig_00000003\nGGG\n"

    def setUp(self):
        super().setUp()
        self.s = script("label_binned_contigs.py")

    def test_the_bin_gets_into_the_id(self):
        rows = self.s.read_refined_bins(self.file("refined", self.REFINED))
        self.assertEqual([(r["bin_id"], r["assembly_id"], r["contig_id"], r["seqname"]) for r in rows],
                         [("000001", "a1", "contig_00000002", "a1:bin_000001@contig_00000002"),
                          ("000002", "a1", "contig_00000003", "a1:bin_000002@contig_00000003")])

    def test_table(self):
        self.s.write_table(self.folder / "t.tsv", [{"a": 1, "b": "x"}])
        self.assertEqual((self.folder / "t.tsv").read_text(), "a\tb\n1\tx\n")

    def test_only_binned_contigs_are_copied(self):
        out = io.StringIO()
        self.s.write_binned_contigs(self.file("c.fa", self.CONTIGS), {"a1:bin_NA@contig_00000002": "new"}, out)
        self.assertEqual(out.getvalue(), ">new\nCCC\nC\n")

    def test_as_the_rule_calls_it_with_and_without_bins(self):
        contigs, table = self.file("c.fa", self.CONTIGS), self.folder / "t.tsv"
        _, out, _ = call("label_binned_contigs.py", self.file("refined", self.REFINED), table, contigs)
        self.assertEqual(out, ">a1:bin_000001@contig_00000002\nCCC\nC\n>a1:bin_000002@contig_00000003\nGGG\n")
        self.assertEqual(len(table.read_text().splitlines()), 3)
        self.assertEqual(call("label_binned_contigs.py", self.file("refined", ""), table, contigs), (0, "", ""))
        self.assertEqual(table.read_text(), "")


class ProvidedAssemblies(Scripts):
    WANTED = ">a1:bin_NA@contig_00000001\nACG\nTTT\n>a1:bin_NA@contig_00000002\nGGG\n>a1:bin_NA@contig_00000003\n"

    def test_gzipped_by_default(self):
        self.assertEqual(call("rename_provided_assemblies.py", "-i", self.file("c.fa", FASTA), "-a", "a1", folder=self.folder)[0], 0)
        with gzip.open(self.folder / "a1.fa.gz", "rt") as handle:
            self.assertEqual(handle.read(), self.WANTED)

    def test_from_gzip_to_plain(self):
        with gzip.open(self.folder / "c.fa.gz", "wt") as handle:
            handle.write(FASTA)
        call("rename_provided_assemblies.py", "-i", "c.fa.gz", "-a", "a1", "--no-gzip", folder=self.folder)
        self.assertEqual((self.folder / "a1.fa").read_text(), self.WANTED)


class FixAnnotations(Scripts):
    def test_the_scaffold_is_the_part_before_the_at(self):
        call("fix_annotations.py", self.file("in.tsv", "\tfasta\tx\nbin1@c1\told\t5\nalone\n"), self.folder / "out.tsv")
        self.assertEqual((self.folder / "out.tsv").read_text(), "\tfasta\tx\nbin1@c1\tbin1\t5\nalone\n")


if __name__ == "__main__":
    unittest.main()
