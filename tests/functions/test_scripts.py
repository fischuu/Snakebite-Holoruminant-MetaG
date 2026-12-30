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

    BINETTE = "a1:bin_NA@contig_00000002\tbinette_bin1\na1:bin_NA@contig_00000003\tbinette_bin12\n"

    def test_the_tables_of_both_refiners(self):
        both = [{"binnew": "x", "contig": "c"}]
        self.assertEqual(self.s.refined_contigs(["binnew\tcontig\n", "x\tc\n"]), both)
        self.assertEqual(self.s.refined_contigs(["c\tx\n"]), both)
        self.assertEqual(self.s.refined_contigs([]), [])
        self.assertEqual([self.s.bin_number(name) for name in ("results/a1/magscot_cleanbin_000001", "binette_bin1", "binette_bin12")],
                         ["000001", "000001", "000012"])
        rows = self.s.read_refined_bins(self.file("refined", self.BINETTE))
        self.assertEqual([r["seqname"] for r in rows], ["a1:bin_000001@contig_00000002", "a1:bin_000012@contig_00000003"])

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


class MagSummary(Scripts):
    TAX = "d__Bacteria;p__Bacillota;c__Clostridia;o__Lachnospirales;f__Lachnospiraceae;g__Blautia;s__"

    def setUp(self):
        super().setUp()
        self.s = script("mag_summary.py")

    def test_names_without_the_endings_of_the_tools(self):
        self.assertEqual([self.s.genome_name(n) for n in ("x/a1:bin_000001.fa.gz", "a1:bin_000001.fa", "a1:bin_000001", "g.fna", "g.fasta.gz")],
                         ["a1:bin_000001", "a1:bin_000001", "a1:bin_000001", "g", "g"])

    def test_statistics_of_a_fasta(self):
        plain = self.file("g.fa", ">c1 x\nACGT\nAC\n>c2\nGGGGGGGGNN\n>c3\nTT\n")
        self.assertEqual(self.s.fasta_statistics(plain), {"size_bp": 18, "contigs": 3, "n50_bp": 10, "gc_percent": "68.75"})
        with gzip.open(self.folder / "g.fa.gz", "wt") as packed:
            packed.write(">c1\nacgt\n>c2\nAT\n>c3\nAT\n")
        self.assertEqual(self.s.fasta_statistics(self.folder / "g.fa.gz"), {"size_bp": 8, "contigs": 3, "n50_bp": 4, "gc_percent": "25.00"})
        self.assertEqual(self.s.fasta_statistics(self.file("none.fa", "")), {"size_bp": 0, "contigs": 0, "n50_bp": 0, "gc_percent": "NA"})

    def test_the_classes_of_the_report(self):
        q = self.s.quality_class
        self.assertEqual([q("95", "1"), q(90, 4.99), q(90, 5), q("50.0", "9.9"), q(49.9, 0), q(92, 12), q("", "1"), q(None, None)],
                         ["High", "High", "Medium", "Medium", "Low", "Low", "NA", "NA"])

    def test_ranks_of_gtdb(self):
        found = self.s.ranks(self.TAX + "Blautia wexlerae")
        self.assertEqual((found["domain"], found["family"], found["species"]), ("Bacteria", "Lachnospiraceae", "Blautia wexlerae"))
        self.assertEqual(self.s.ranks(self.TAX)["species"], "NA")
        self.assertEqual(set(self.s.ranks("Unclassified Bacteria").values()) | set(self.s.ranks(None).values()), {"NA"})

    def test_tables_by_the_name_of_the_genome(self):
        rows = self.s.read_table(self.file("t.tsv", "Name\tCompleteness\na1:bin_000001.fa\t61.5\n"), "Name")
        self.assertEqual(rows, {"a1:bin_000001": {"Name": "a1:bin_000001.fa", "Completeness": "61.5"}})
        self.assertEqual(self.s.read_table(self.file("empty.tsv", ""), "Name"), {})
        with self.assertRaises(SystemExit) as stopped:
            self.s.read_table(self.file("other.tsv", "Genome\tScore\ng1\t90\n"), "Name")
        self.assertIn("has no column Name. Its columns: Genome, Score", str(stopped.exception))

    def test_drams_names_only_end_like_ours(self):
        rows = {"cat.fa_a1:bin_000001": 1, "cat.fa_x_a1:bin_000001": 2, "a2:bin_000001": 3, "other": 4}
        self.assertEqual(self.s.rows_by_ending(rows, ["a1:bin_000001", "x_a1:bin_000001", "a2:bin_000001", "a3:bin_000001"]),
                         {"a1:bin_000001": 1, "x_a1:bin_000001": 2, "a2:bin_000001": 3})

    def project(self):
        genomes = self.folder / "genomes"
        genomes.mkdir()
        for name, sequence in (("a1:bin_000001", "ACGTACGTAC"), ("a2:bin_000007", "GGGG")):
            with gzip.open(genomes / f"{name}.fa.gz", "wt") as packed:
                packed.write(f">{name}@contig_00000001\n{sequence}\n>{name}@contig_00000002\nAT\n")
        (genomes / "notes.txt").write_text("not a genome")
        return (genomes,
                self.file("checkm2.tsv", "Name\tCompleteness\tContamination\na1:bin_000001.fa\t95.5\t1.2\na2:bin_000007.fa\t61.5\t0.09\n"),
                self.file("gtdbtk.tsv", f"user_genome\tclassification\na1:bin_000001\t{self.TAX}Blautia wexlerae\n"),
                self.file("dram.tsv", "genome\t5S rRNA\t16S rRNA\t23S rRNA\ttRNA count\ncat.fa_a1:bin_000001\t1\t\t2 present\t19\n"))

    def test_as_the_rule_calls_it(self):
        code, out, err = call("mag_summary.py", *self.project())
        self.assertEqual((code, err), (0, "2 genomes, 1 with a taxonomy, 1 in DRAM's table\n"))
        lines = [line.split("\t") for line in out.splitlines()]
        self.assertEqual(lines[0], self.s.COLUMNS)
        self.assertEqual(lines[1], ["a1:bin_000001", "a1", "000001", "12", "2", "10", "41.67", "95.5", "1.2", "High", self.TAX + "Blautia wexlerae",
                                    "Bacteria", "Bacillota", "Clostridia", "Lachnospirales", "Lachnospiraceae", "Blautia", "Blautia wexlerae", "1", "NA", "2 present", "19"])
        self.assertEqual(lines[2], ["a2:bin_000007", "a2", "000007", "6", "2", "4", "66.67", "61.5", "0.09", "Medium"] + ["NA"] * 12)
        self.assertEqual(len(lines), 3)

    def test_empty_tables_of_the_other_tools_and_what_stops_it(self):
        genomes, checkm2, _, _ = self.project()
        empty = self.file("empty.tsv", "")
        code, out, _ = call("mag_summary.py", genomes, checkm2, empty, empty)
        self.assertEqual((code, out.splitlines()[1].split("\t")[9:12]), (0, ["High", "NA", "NA"]))
        code, out, err = call("mag_summary.py", genomes, self.file("one.tsv", "Name\tCompleteness\tContamination\na1:bin_000001.fa\t95\t1\n"), empty, empty)
        self.assertEqual((code, out), (1, ""))
        self.assertIn("has no line for 1 of 2 genomes", err)
        self.assertIn("a2:bin_000007", err)
        (self.folder / "none").mkdir()
        self.assertIn("has no genomes", call("mag_summary.py", self.folder / "none", checkm2, empty, empty)[2])
        self.assertIn("Usage: mag_summary.py", call("mag_summary.py", genomes)[2])


if __name__ == "__main__":
    unittest.main()
