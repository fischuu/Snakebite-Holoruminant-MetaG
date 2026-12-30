"""The functions of this pipeline's own rules, and of its Snakefile"""
import contextlib
import io
import tempfile
import types
import unittest
from pathlib import Path

import pandas as pd
import yaml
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

    def test_names_that_could_be_cut_at_the_wrong_place(self):
        sheet = pd.DataFrame([["s.1", "L 1", "a", "b", "a1, rumen:2"], ["s2", "L1", "c", "d", "a1"], ["_s3", "L-1_x", "e", "f", None]],
                             columns=["sample_id", "library_id", "forward_filename", "reverse_filename", "assembly_ids"])
        with self.assertRaises(ValueError) as stop:
            self.f.validate_samples(sheet, "x.tsv")
        message = str(stop.exception)
        self.assertRegex(message, r"Names in sample_id.*\n'_s3', 's\.1'\n")
        self.assertRegex(message, r"Names in library_id.*\n'L 1'\n")
        self.assertRegex(message, r"Names in assembly_ids.*\n'rumen:2'\n")
        self.assertNotIn("'a1'", message)
        self.assertNotIn("L-1_x", message)

    def test_a_row_without_a_name(self):
        with self.assertRaisesRegex(ValueError, r"(?s)Rows without sample_id or library_id.*s9"):
            self.f.validate_samples(self.sheet(["s9", None, "a", "b"], ["s2", "L1", "c", "d"]), "x.tsv")

    def test_two_libraries_that_share_one_joined_name(self):
        """phyloFlash's files are <sample_id>_<library_id>, so a_b + c and a + b_c would be one file"""
        with self.assertRaises(ValueError) as stop:
            self.f.validate_samples(self.sheet(["a_b", "c", "r1", "r2"], ["a", "b_c", "r3", "r4"], ["a", "c", "r5", "r6"]), "x.tsv")
        self.assertRegex(str(stop.exception), r"(?s)same name once sample_id and library_id are joined.*a_b +c .*\n *a +b_c ")
        self.assertNotIn("r5", str(stop.exception))
        # The same library twice is another problem, and is named only as that
        with self.assertRaises(ValueError) as stop:
            self.f.validate_samples(self.sheet(["s1", "L1", "a", "b"], ["s1", "L1", "c", "d"]), "x.tsv")
        self.assertNotIn("joined with _", str(stop.exception))

    def test_assemblies_of_a_cell(self):
        self.assertEqual(self.f.split_assembly_ids("a1, all"), ["a1", "all"])
        self.assertEqual(self.f.split_assembly_ids(float("nan")), [])

    def test_the_first_storage_that_is_set(self):
        self.assertEqual(self.f.choose_temp("/shm", "/nvme", "/tmp"), "/shm")
        self.assertEqual(self.f.choose_temp("", "", "/tmp"), "/tmp")
        with self.assertRaises(RuntimeError):
            self.f.choose_temp("", "", "")


class Settings(unittest.TestCase):
    """A project's params.yaml is older than the pipeline's as soon as the pipeline is updated"""
    def setUp(self):
        self.f = rules("Snakefile", pd=pd, yaml=yaml)
        self.default = {"assemble": {"drep": {"comp": 50, "con": 10}, "megahit": {"kmin": 21}}, "hmmer": {"domt": {"fe": 54.4}}, "new": 1}

    def test_missing_settings_come_from_the_pipeline(self):
        own = {"assemble": {"drep": {"con": 5}}, "hmmer": {"domt": {"fe": 60}}}
        merged, taken, unknown = self.f.with_defaults(own, self.default)
        self.assertEqual(merged, {"assemble": {"drep": {"con": 5, "comp": 50}, "megahit": {"kmin": 21}}, "hmmer": {"domt": {"fe": 60}}, "new": 1})
        self.assertEqual(taken, ["assemble: drep: comp", "assemble: megahit", "new"])
        self.assertEqual(unknown, [])

    def test_the_own_settings_keep_their_order(self):
        """The settings of a tool are a parameter of its rule, and Snakemake runs a rule again if a parameter changes"""
        merged, _, _ = self.f.with_defaults({"assemble": {"megahit": {"kmin": 27}, "drep": {"con": 5, "comp": 60}}}, self.default)
        self.assertEqual(list(merged["assemble"]), ["megahit", "drep"])
        self.assertEqual(list(merged["assemble"]["drep"]), ["con", "comp"])

    def test_settings_that_the_pipeline_does_not_know(self):
        own = {"assemble": {"drep": {"comp": 50, "con": 10, "contamination": 5}, "megahit": {"kmin": 21}}, "hmmer": {"domt": {"fe": 1, "mine": 2}}, "new": 1}
        merged, taken, unknown = self.f.with_defaults(own, self.default, open_=["hmmer: domt"])
        self.assertEqual((taken, unknown), ([], ["assemble: drep: contamination"]))
        self.assertEqual(merged, own)
        self.assertEqual(self.f.with_defaults(own, self.default)[2], ["assemble: drep: contamination", "hmmer: domt: mine"])

    def test_an_empty_file(self):
        self.assertEqual(self.f.with_defaults(None, {"a": 1}), ({"a": 1}, ["a"], []))

    def test_reading_the_files_and_saying_what_was_taken(self):
        with tempfile.TemporaryDirectory() as folder:
            (Path(folder) / "workflow").mkdir()
            (Path(folder) / "config").mkdir()
            (Path(folder) / "config/params.yaml").write_text("drep:\n  comp: 50  # percent\n  con: 10\n")
            (Path(folder) / "own.yaml").write_text("drep:\n  comp: 70\n  cnt: 5\n")
            self.assertEqual(self.f.read_yaml(Path(folder) / "own.yaml"), {"drep": {"comp": 70, "cnt": 5}})
            for remote, lines in [(False, 2), (True, 0)]:
                self.f.workflow = types.SimpleNamespace(basedir=str(Path(folder) / "workflow"), remote_exec=remote)
                out = io.StringIO()
                with contextlib.redirect_stdout(out):
                    settings = self.f.read_settings(str(Path(folder) / "own.yaml"), "params.yaml")
                self.assertEqual(settings, {"drep": {"comp": 70, "cnt": 5, "con": 10}})
                self.assertEqual(len(out.getvalue().splitlines()), lines)
                if lines:
                    self.assertRegex(out.getvalue(), r"\[INFO\] .*own.yaml doesn't have these settings.*: drep: con\n")
                    self.assertRegex(out.getvalue(), r"\[WARN\] .*doesn't know.*: drep: cnt\n")


    def test_how_the_names_of_diamonds_hits_are_read(self):
        settings = {"read_annotate": {"diamond": {"max-target-seqs": 1, "names": {"cazy": "families", "kegg": "whole", "mine": "sideways"}}},
                    "contig_annotate": {"diamond": {"names": {}}}, "quantify": {}}
        names = rules("Snakefile", pd=pd, yaml=yaml, params=settings).diamond_names
        self.assertEqual(names("read_annotate", "cazy"), "families")
        self.assertEqual(names("read_annotate", "kegg"), "whole")
        # A database that nobody wrote a line for works too, and so does a params file from before the setting
        self.assertEqual(names("read_annotate", "uniref"), "whole")
        self.assertEqual(names("contig_annotate", "cazy"), "whole")
        self.assertEqual(names("quantify", "cazy"), "whole")
        with self.assertRaisesRegex(ValueError, 'read_annotate: diamond: names: mine is "sideways"'):
            names("read_annotate", "mine")


class Reads(unittest.TestCase):
    def setUp(self):
        self.f = rules("reads/__functions__.smk", samples=SAMPLES)

    def test_files_of_a_library_that_is_in_two_assemblies(self):
        library = wildcards(sample_id="s1", library_id="L1")
        self.assertEqual((self.f.get_forward(library), self.f.get_reverse(library)), ("s1_1.fq.gz", "s1_2.fq.gz"))
        self.assertEqual(self.f._reads_sample_row(library)["forward_adapter"], "AAA")

    def test_an_unknown_library(self):
        with self.assertRaisesRegex(ValueError, "found 0"):
            self.f.get_forward(wildcards(sample_id="s2", library_id="L2"))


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

    def test_the_bams_of_the_binners(self):
        every = wildcards(assembly_id="all")
        self.assertEqual(self.functions().assembly_bams(every), [Path("map/all.s1.L1.mapped.bam"), Path("map/all.s2.L1.mapped.bam")])
        # the same name for both kinds of alignment, as the binners don't have to know which one the project keeps
        self.assertEqual(self.functions(ALIGN_EXT="bam").assembly_bams(wildcards(assembly_id="a1"))[1], Path("map/a1.s1.L2.mapped.bam"))


    def test_semibin2_settings(self):
        settings = {"semibin2": {"run": "True", "min_contig_len": 1500, "environment": "", "extra": "--random-seed 1"}}
        # without run, as switching it may not make SemiBin2 run again
        self.assertEqual(self.functions().semibin2_settings(settings), {"min_contig_len": 1500, "environment": "", "extra": "--random-seed 1"})

    def test_the_table_of_bins_for_the_refiner(self):
        f = self.functions(switch=rules("helpers/__functions__.smk").switch)
        for run, table in (("False", "three"), (False, "three"), ("True", "four"), (True, "four"), ("yes", "four")):
            self.assertEqual(f.refiner_bin_table({"semibin2": {"run": run}}, "three", "four"), table, run)
        with self.assertRaisesRegex(ValueError, "assemble: semibin2: run is \"maybe\""):
            f.refiner_bin_table({"semibin2": {"run": "maybe"}}, "three", "four")

    def test_refiner_folder(self):
        folders = {"magscot": Path("m"), "binette": Path("b")}
        self.assertEqual([self.functions().refiner_folder(name, folders) for name in folders], [Path("m"), Path("b")])
        for wrong in ("MAGScoT", "binnete", ""):
            with self.assertRaisesRegex(ValueError, f'refiner is "{wrong}" in config.yaml. It has to be magscot or binette.'):
                self.functions().refiner_folder(wrong, folders)

    def test_drep_quality(self):
        f, table = self.functions(), Path("drep/checkm2_bins.csv")
        before = {"completeness": 50, "contamination": 50, "P_ani": 0.9, "S_ani": 0.95, "nc": 0.1, "extra": " "}
        # checkm1, also from a params file before 0.9 without quality: dRep's settings as they were, and no table as input
        self.assertEqual(f.drep_settings({**before, "quality": "checkm1"}, table), before)
        self.assertEqual(list(f.drep_settings({**before, "quality": "checkm1"}, table)), list(before))
        self.assertEqual(f.drep_settings(before, table), before)
        self.assertEqual(f.drep_quality_table(before, table), [])
        # checkm2: the table as input, and as --genomeInfo in extra
        self.assertEqual(f.drep_settings({**before, "quality": "checkm2"}, table), {**before, "extra": "--genomeInfo drep/checkm2_bins.csv"})
        self.assertEqual(f.drep_settings({**before, "extra": "--SkipSecondary", "quality": "checkm2"}, table)["extra"],
                         "--SkipSecondary --genomeInfo drep/checkm2_bins.csv")
        self.assertEqual(f.drep_quality_table({**before, "quality": "checkm2"}, table), [table])
        for wrong in ("CheckM2", "checkm", ""):
            with self.assertRaisesRegex(ValueError, f'assemble: drep: quality is "{wrong}" in params.yaml'):
                f.drep_settings({**before, "quality": wrong}, table)


class OtherModules(unittest.TestCase):
    def coverm(self, **settings):
        mode = {"methods": ["count", "tpm"], "proper_pairs_only": False, "min_read_percent_identity": 0, "min_read_aligned_percent": 0, **settings}
        return rules("quantify/__functions__.smk", COVERM=Path("coverm"), SAMPLE_LIBRARY=[["s1", "L1"], ["s2", "L1"]],
                     params={"quantify": {"coverm": {"genome": mode, "contig": mode}},
                             "contig_annotate": {"coverm": {**mode, "methods": ["length"]}}})

    def test_coverm_tables(self):
        # one table per library, which has all methods
        self.assertEqual(self.coverm().coverm_library_tables("genome"), [Path("coverm/genome/s1.L1.tsv"), Path("coverm/genome/s2.L1.tsv")])
        self.assertEqual(self.coverm().coverm_library_tables("contig")[1], Path("coverm/contig/s2.L1.tsv"))

    def test_coverm_settings(self):
        f = self.coverm(min_read_percent_identity=95)
        self.assertEqual(f.coverm_settings("genome"), (f.params["quantify"]["coverm"]["genome"], "quantify: coverm: genome"))
        self.assertEqual(f.coverm_settings("assembly"), (f.params["contig_annotate"]["coverm"], "contig_annotate: coverm"))
        # the assemblies have settings of their own, and a message names them
        self.assertEqual(f.coverm_methods("assembly"), ["length"])
        f.params["contig_annotate"]["coverm"].update(methods=[], proper_pairs_only="yes")
        with self.assertRaisesRegex(ValueError, "^contig_annotate: coverm: methods in the params file is empty"):
            f.coverm_methods("assembly")
        with self.assertRaisesRegex(ValueError, "^contig_annotate: coverm: proper_pairs_only in the params file is 'yes'"):
            f.coverm_filters("assembly")

    def test_coverm_assembly_tables(self):
        # only the libraries that belong to the assembly
        belongs = {"coasm": [("s1", "L1"), ("s2", "L1")], "s1": [("s1", "L1")]}
        f = rules("contig_annotate/__functions__.smk", CONTIG_COVERM=Path("coverm"), libraries_of_assembly=belongs.get)
        self.assertEqual(f.coverm_assembly_tables(wildcards(assembly_id="coasm")), [Path("coverm/coasm/s1.L1.tsv"), Path("coverm/coasm/s2.L1.tsv")])
        self.assertEqual(f.coverm_assembly_tables(wildcards(assembly_id="s1")), [Path("coverm/s1/s1.L1.tsv")])

    def test_coverm_methods(self):
        self.assertEqual(self.coverm().coverm_methods("genome"), ["count", "tpm"])
        self.assertEqual(self.coverm(methods="tpm count").coverm_methods("contig"), ["tpm", "count"])
        for methods, said in (([], "is empty"), (None, "is empty"), (["tpm", "count", "tpm"], "has tpm more than once"),
                              (["count", "metabat"], "has metabat"), (["coverage_histogram"], "has coverage_histogram")):
            with self.assertRaises(ValueError) as stopped:
                self.coverm(methods=methods).coverm_methods("contig")
            self.assertIn("quantify: coverm: contig: methods in the params file " + said, str(stopped.exception))

    def test_coverm_filters(self):
        self.assertEqual(self.coverm().coverm_filters("genome"), "")
        self.assertEqual(self.coverm(proper_pairs_only=True).coverm_filters("contig"), "--proper-pairs-only")
        self.assertEqual(self.coverm(proper_pairs_only=True, min_read_percent_identity=95, min_read_aligned_percent=75.5).coverm_filters("genome"),
                         "--proper-pairs-only --min-read-percent-identity 95 --min-read-aligned-percent 75.5")
        for setting, value in (("proper_pairs_only", "yes"), ("proper_pairs_only", 1), ("min_read_percent_identity", "95"),
                               ("min_read_percent_identity", True), ("min_read_aligned_percent", 101), ("min_read_aligned_percent", -1)):
            with self.assertRaises(ValueError) as stopped:
                self.coverm(**{setting: value}).coverm_filters("genome")
            self.assertIn(f"quantify: coverm: genome: {setting} in the params file is {value!r}", str(stopped.exception))

    def test_kraken2_batches(self):
        f = rules("read_annotate/__functions__.smk")
        libraries = [("s1", "L1"), ("s1", "L2"), ("s2", "L1"), ("s3", "L1")]
        # one batch: all libraries in one job, in the order of the sheet, under the rule's name from before 0.9
        self.assertEqual(f.kraken2_batches(libraries, 1), [(0, libraries)])
        self.assertEqual(f.kraken2_rule_name(0, 1), "read_annotate__kraken2__assign")
        # CRC-32 of "s1.L1", "s1.L2", "s2.L1", "s3.L1" with cksum -o 3: 252090655, 2517616805, 498284273, 2769244564,
        # so modulo 3 the batches 1, 2, 2, 1, and batch 0 is empty and left out
        three = [(1, [("s1", "L1"), ("s3", "L1")]), (2, [("s1", "L2"), ("s2", "L1")])]
        self.assertEqual(f.kraken2_batches(libraries, 3), three)
        self.assertEqual(f.kraken2_batches(libraries, "3"), three)
        self.assertEqual(f.kraken2_rule_name(2, 3), "read_annotate__kraken2__assign__batch2")
        # a library taken out doesn't move the others
        self.assertEqual(f.kraken2_batches(libraries[1:], 3), [(1, [("s3", "L1")]), (2, [("s1", "L2"), ("s2", "L1")])])
        for wrong in (0, -2, "two", 1.5, True, None):
            with self.assertRaisesRegex(ValueError, f'kraken2: batches is "{wrong}" in params.yaml'):
                f.kraken2_batches(libraries, wrong)

    def test_bakta_options(self):
        f = rules("mag_annotate/__functions__.smk")
        # off: the options exactly as before, so that Snakemake sees the same params
        self.assertEqual(f.bakta_options({"additional_options": " --skip-crispr --skip-plot ", "meta": False}), " --skip-crispr --skip-plot ")
        self.assertEqual(f.bakta_options({"additional_options": " --skip-crispr "}), " --skip-crispr ")
        self.assertEqual(f.bakta_options({"additional_options": " --skip-crispr --skip-plot ", "meta": True}), " --skip-crispr --skip-plot --meta ")
        # not twice, if additional_options has it already
        self.assertEqual(f.bakta_options({"additional_options": "--meta", "meta": True}), "--meta")
        for wrong in ("True", "yes", 1, None):
            with self.assertRaisesRegex(ValueError, f'bakta: meta is "{wrong}"'):
                f.bakta_options({"additional_options": "", "meta": wrong})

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
                  checkpoints=types.SimpleNamespace(contig_annotate__prodigal__cut=Checkpoint()),
                  glob_wildcards=lambda pattern: asked.append(pattern) or types.SimpleNamespace(i=["01", "00"]),
                  expand=lambda pattern, i, assembly_id: [str(pattern).format(i=x, assembly_id=assembly_id) for x in i])
        w = Wildcards(assembly_id="a1")
        self.assertEqual(f.contig_annotate_aggregate_assembly_eggnog_search(w),
                         [f"eggnog/a1/Chunks/prodigal.chunk.{i}.emapper.seed_orthologs" for i in ("00", "01")])
        self.assertEqual(f.contig_annotate_aggregate_annotations_eggnog_search(w),
                         [f"eggnog/a1/Chunks/prodigal.chunk.{i}.emapper.annotations" for i in ("00", "01")])
        self.assertEqual(asked, [{"assembly_id": "a1"}, "cut/a1/prodigal.chunk.{i}"] * 2)
        # the chunks in the order of the proteins, however the folder lists them
        self.assertEqual(f.eggnog_chunks(w), ["00", "01"])

    def test_remag_gets_every_alignment(self):
        f = rules("eukaryote/__functions__.smk", assembly_alignments=lambda w: [f"{w.assembly_id}.x.bam", f"{w.assembly_id}.y.bam"])
        self.assertEqual(f.compose_coverage_args_for_remag(wildcards(assembly_id="a1")), "--coverage a1.x.bam --coverage a1.y.bam")


if __name__ == "__main__":
    unittest.main()
