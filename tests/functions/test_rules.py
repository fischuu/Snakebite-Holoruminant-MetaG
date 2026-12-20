"""The functions of this pipeline's own rules, and of its Snakefile"""
import types
import unittest
from pathlib import Path

import pandas as pd
from pipeline import rules, wildcards

# s1 has two libraries. s1.L1 goes into two assemblies, so it has two rows once the assemblies are split up
SAMPLES = pd.DataFrame(
    [["s1", "L1", "s1_1.fq.gz", "s1_2.fq.gz", "AAA", "CCC", "a1"], ["s1", "L1", "s1_1.fq.gz", "s1_2.fq.gz", "AAA", "CCC", "all"],
     ["s1", "L2", "s1b_1.fq.gz", "s1b_2.fq.gz", "AAG", "CCG", "a1"], ["s2", "L1", "s2_1.fq.gz", "s2_2.fq.gz", "AAT", "CCT", "all"]],
    columns=["sample_id", "library_id", "forward_filename", "reverse_filename", "forward_adapter", "reverse_adapter", "assembly_id"])


class SampleSheet(unittest.TestCase):
    def setUp(self):
        self.f = rules("Snakefile", pd=pd)

    def sheet(self, *rows):
        return pd.DataFrame(rows, columns=["sample_id", "library_id", "forward_filename", "reverse_filename"])

    def test_a_correct_sheet(self):
        self.f.validate_samples(self.sheet(["s1", "L1", "a", "b"], ["s1", "L2", "c", "d"], ["s2", "L1", "e", None], ["s3", "L1", "f", None]), "x")

    def test_the_same_library_twice(self):
        with self.assertRaisesRegex(ValueError, r"(?s)Invalid sample sheet x\.tsv.*Duplicate \(sample_id, library_id\).*s1"):
            self.f.validate_samples(self.sheet(["s1", "L1", "a", "b"], ["s1", "L1", "c", "d"]), "x.tsv")

    def test_the_same_file_twice_also_as_the_other_mate_or_spelled_differently(self):
        for rows in (["s1", "L1", "a", "b"], ["s2", "L1", "c", "a"]), (["s1", "L1", "r/a", "b"], ["s2", "L1", "r/./a", "c"]), (["s1", "L1", "a", "a"],):
            with self.assertRaisesRegex(ValueError, "same forward/reverse file"):
                self.f.validate_samples(self.sheet(*rows), "x")

    def test_assemblies_of_a_cell(self):
        self.assertEqual(self.f.split_assembly_ids("a1, all"), ["a1", "all"])
        self.assertEqual(self.f.split_assembly_ids(float("nan")), [])

    def test_the_first_storage_that_is_set(self):
        self.assertEqual(self.f.choose_temp("/shm", "/nvme", "/tmp"), "/shm")
        self.assertEqual(self.f.choose_temp("", "", "/tmp"), "/tmp")
        with self.assertRaises(RuntimeError):
            self.f.choose_temp("", "", "")


class Reads(unittest.TestCase):
    def setUp(self):
        self.f = rules("reads/__functions__.smk", samples=SAMPLES)

    def test_files_of_a_library_that_is_in_two_assemblies(self):
        library = wildcards(sample="s1", library="L1")
        self.assertEqual((self.f.get_forward(library), self.f.get_reverse(library)), ("s1_1.fq.gz", "s1_2.fq.gz"))
        self.assertEqual(self.f._reads_sample_row(library)["forward_adapter"], "AAA")

    def test_an_unknown_library(self):
        with self.assertRaisesRegex(ValueError, "found 0"):
            self.f.get_forward(wildcards(sample="s2", library="L2"))


class Preprocess(unittest.TestCase):
    def functions(self, *hosts):
        return rules("preprocess/__functions__.smk", samples=SAMPLES, HOST_NAMES=list(hosts), HOST_MAPPING=Path("hosts"), FASTP=Path("fastp"))

    def test_adapters_and_read_groups(self):
        f, library = self.functions(), wildcards(sample_id="s1", library_id="L2")
        self.assertEqual((f.get_forward_adapter(library), f.get_reverse_adapter(library)), ("AAG", "CCG"))
        self.assertEqual(f.compose_rg_id(library), "s1_L2")
        self.assertEqual(f.compose_rg_extra(library), "LB:s1_L2\tPL:Illumina\tSM:s1")
        with self.assertRaisesRegex(ValueError, "library_id='L9'; found 0"):
            f._sample_row(wildcards(sample_id="s1", library_id="L9"))

    def test_each_host_gets_what_the_one_before_left(self):
        f = self.functions("human", "cow")
        first, second = (wildcards(sample_id="s1", library_id="L1", genome=g) for g in ("human", "cow"))
        self.assertEqual(f.reads_for_host_mapping(1)(first), Path("fastp/s1.L1_1.fq.gz"))
        self.assertEqual(f.reads_for_host_mapping(2)(second), Path("hosts/nonhuman/s1.L1_2.fq.gz"))
        self.assertEqual(f.reads_after_last_host(1)(second), Path("hosts/noncow/s1.L1_1.fq.gz"))

    def test_without_hosts(self):
        self.assertEqual(self.functions().reads_after_last_host(2)(wildcards(sample_id="s1", library_id="L1")), Path("fastp/s1.L1_2.fq.gz"))

    def test_paths(self):
        f = self.functions()
        self.assertEqual(f._reads_left_by_host("cow"), Path("hosts/noncow"))
        self.assertEqual(f._mate_file(Path("x"), wildcards(sample_id="s1", library_id="L1"), 2), Path("x/s1.L1_2.fq.gz"))


class Assemble(unittest.TestCase):
    def functions(self, **names):
        return rules("assemble/__functions__.smk", **{**dict(samples=SAMPLES, HOST_NAMES=["cow"], CLEAN_READS=Path("clean"), FASTP=Path("fastp"),
                                                             ASSEMBLY_MAPPING=Path("map"), ALIGN_EXT="cram"), **names})

    def test_libraries(self):
        f = self.functions()
        self.assertEqual(f.libraries_of_assembly("a1"), [("s1", "L1"), ("s1", "L2")])
        self.assertEqual(f.libraries_of_assembly("all"), [("s1", "L1"), ("s2", "L1")])

    def test_reads_as_a_list_and_for_megahit(self):
        a1 = wildcards(assembly_id="a1")
        self.assertEqual(self.functions().assembly_reads(1)(a1), ["clean/s1.L1_1.fq.gz", "clean/s1.L2_1.fq.gz"])
        self.assertEqual(self.functions(HOST_NAMES=[]).assembly_reads(2, ",")(a1), "fastp/s1.L1_2.fq.gz,fastp/s1.L2_2.fq.gz")

    def test_alignments_and_their_indexes(self):
        every = wildcards(assembly_id="all")
        self.assertEqual(self.functions().assembly_alignments(every), [Path("map/all.s1.L1.cram"), Path("map/all.s2.L1.cram")])
        self.assertEqual(self.functions().assembly_alignment_indexes(every), ["map/all.s1.L1.cram.crai", "map/all.s2.L1.cram.crai"])
        self.assertEqual(self.functions(ALIGN_EXT="bam").assembly_alignment_indexes(every)[0], "map/all.s1.L1.bam.bai")


class OtherModules(unittest.TestCase):
    def test_coverm_tables(self):
        f = rules("quantify/__functions__.smk", COVERM=Path("coverm"), SAMPLE_LIBRARY=[["s1", "L1"], ["s2", "L1"]])
        self.assertEqual(f.coverm_library_tables("genome")(wildcards(method="count")),
                         [Path("coverm/genome/count/s1.L1.tsv"), Path("coverm/genome/count/s2.L1.tsv")])

    def phylophlan(self, entries):
        f = rules("mag_annotate/__functions__.smk", features={"databases": {"phylophlan": entries}})
        return tuple(f.phylophlan_sgb_database(part)(None) for part in ("folder", "name"))

    def test_phylophlan_database(self):
        self.assertEqual(self.phylophlan({"sgb": "/db/phylophlan/SGB.Jun23/", "other": "/x/y"}), ("/db/phylophlan", "SGB.Jun23"))
        self.assertEqual(self.phylophlan({"sgb": "SGB.Jun23"}), (".", "SGB.Jun23"))

    def test_phylophlan_database_of_an_older_features_yaml(self):
        self.assertEqual(self.phylophlan({"phylophlan": "/db/phylophlan/phylophlan/"}), ("/db/phylophlan", "SGB.Jun23"))
        with self.assertRaisesRegex(ValueError, "phylophlan: sgb:"):
            self.phylophlan(None)

    def test_eggnog_chunks(self):
        asked = []

        class Checkpoint:
            def get(self, **wildcards):
                asked.append(wildcards)
                return types.SimpleNamespace(output=["cut/a1"])

        class Wildcards(dict):
            assembly_id = "a1"

        f = rules("contig_annotate/__functions__.smk", CONTIG_EGGNOG=Path("eggnog"),
                  checkpoints=types.SimpleNamespace(contig_annotate__cut_prodigal=Checkpoint()),
                  glob_wildcards=lambda pattern: asked.append(pattern) or types.SimpleNamespace(i=["00", "01"]),
                  expand=lambda pattern, i, assembly_id: [str(pattern).format(i=x, assembly_id=assembly_id) for x in i])
        w = Wildcards(assembly_id="a1")
        self.assertEqual(f.contig_annotate_aggregate_assembly_eggnog_search(w),
                         [f"eggnog/a1/Chunks/prodigal.chunk.{i}.emapper.seed_orthologs" for i in ("00", "01")])
        self.assertEqual(f.contig_annotate_aggregate_annotations_eggnog_search(w),
                         [f"eggnog/a1/Chunks/prodigal.chunk.{i}.emapper.annotations" for i in ("00", "01")])
        self.assertEqual(asked, [{"assembly_id": "a1"}, "cut/a1/prodigal.chunk.{i}"] * 2)

    def test_remag_gets_every_alignment(self):
        f = rules("eukaryote/__functions__.smk", assembly_alignments=lambda w: [f"{w.assembly_id}.x.bam", f"{w.assembly_id}.y.bam"])
        self.assertEqual(f.compose_coverage_args_for_remag(wildcards(assembly_id="a1")), "--coverage a1.x.bam --coverage a1.y.bam")


if __name__ == "__main__":
    unittest.main()
