"""workflow/scripts/result_checksums.py, function by function. This file is the same in all pipelines that have the script.
The script together with Snakemake and SLURM is tested in tests/result_checksums/ of Snakebite-Holoruminant-MetaG."""
import contextlib
import hashlib
import io
import os
import tempfile
import time
import types
import unittest
from pathlib import Path

from pipeline import call, script


def md5(text):
    return hashlib.md5(text.encode()).hexdigest()


class Checksums(unittest.TestCase):
    """Each test runs in an empty project folder, as the script works with paths relative to it"""

    def setUp(self):
        self.s = script("result_checksums.py")
        folder, before = tempfile.TemporaryDirectory(), os.getcwd()
        self.addCleanup(folder.cleanup)
        self.addCleanup(os.chdir, before)
        os.chdir(folder.name)

    def write(self, path, text="x"):
        Path(path).parent.mkdir(parents=True, exist_ok=True)
        Path(path).write_text(text)
        return path

    def quiet(self, function, *arguments):
        out, err = io.StringIO(), io.StringIO()
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            result = function(*arguments)
        return result, out.getvalue(), err.getvalue()

    def test_md5(self):
        self.assertEqual(self.s.md5_of(self.write("a", "hello")), md5("hello"))
        self.s.CHUNK = 2
        self.assertEqual(self.s.md5_of("a"), md5("hello"))

    def test_md5_stops_before_the_job_ends(self):
        with self.assertRaises(self.s.OutOfTime):
            self.s.md5_of(self.write("a"), deadline=time.time() - 1)

    def test_files_of_a_folder_without_logs_benchmarks_and_links(self):
        for name in ("b.txt", "a.txt", "deep/c.txt", "run.log", "a.log.try2", "benchmark/a.tsv", "logs/x", ".snakemake_timestamp"):
            self.write(f"results/m/t/{name}")
        os.symlink("a.txt", "results/m/t/link.txt")
        self.assertEqual(list(self.s.files_below("results/m/t")), [f"results/m/t/{n}" for n in ("a.txt", "b.txt", "deep/c.txt")])

    def test_the_list_of_a_file(self):
        for path, expected in [("results/m/t/deep/a", "results/m/t.md5"), ("results/m/t/a", "results/m/t.md5"), ("results/m/a", "results/m.md5"),
                               ("results/a", "results.md5"), ("Rreports/m.pdf", "Rreports.md5"), ("config/a", None), ("results", None)]:
            self.assertEqual(self.s.list_of(path), expected, path)

    def test_a_list_survives_writing_and_reading(self):
        entries = {"t/b": md5("b"), "t/a b": md5("a")}
        self.s.write_list("t.md5", entries)
        self.assertEqual(Path("t.md5").read_text(), f"{md5('a')}  t/a b\n{md5('b')}  t/b\n")
        self.assertEqual(self.s.read_list("t.md5"), entries)
        self.assertEqual(os.listdir("."), ["t.md5"])

    def test_reading_ignores_what_is_no_checksum(self):
        self.write("t.md5", f"# comment\n{md5('a')} *t/a\nshort  t/b\n")
        self.assertEqual(self.s.read_list("t.md5"), {"t/a": md5("a")})

    def test_a_file_is_replaced_in_one_step(self):
        self.write("a", "old")
        self.s.write_atomically("a", "new")
        self.assertEqual((Path("a").read_text(), os.listdir(".")), ("new", ["a"]))

    def job(self, name, outputs, flags=None):
        return self.quiet(self.s.after_job, name, outputs, flags or [set() for _ in outputs], 2)

    def test_from_a_job_to_the_list(self):
        self.write("results/m/t/a", "a")
        self.write("results/m/t/dir/b", "b")
        self.job("m__t__run", ["results/m/t/a", "results/m/t/dir", "results/m/t/gone.done", "results/m/t/temporary"],
                 [set(), {"directory"}, {"touch"}, {"temp"}])
        self.assertEqual(self.s.collect(), (1, []))
        self.assertEqual(self.s.read_list("results/m/t.md5"), {"t/a": md5("a"), "t/dir/b": md5("b"), "t/gone.done": md5("")})
        self.assertEqual(os.listdir("results/.checksums"), [])

    def test_a_job_without_results_leaves_nothing(self):
        self.job("m__t__run", ["results/m/t/a", "elsewhere/b"], [{"temp"}, set()])
        self.assertFalse(Path("results/.checksums").exists())

    def test_a_repeated_job_replaces_what_it_had(self):
        self.write("results/m/t/dir/old", "old")
        self.write("results/m/t/other", "other")
        self.job("m__t__run", ["results/m/t/dir"])
        self.job("m__t__other", ["results/m/t/other"])
        self.s.collect()
        os.remove("results/m/t/dir/old")
        self.write("results/m/t/dir/new", "new")
        self.job("m__t__run", ["results/m/t/dir"])
        self.s.collect()
        self.assertEqual(self.s.read_list("results/m/t.md5"), {"t/dir/new": md5("new"), "t/other": md5("other")})

    def test_a_problem_is_reported_and_does_not_fail_the_job(self):
        self.write("results/m/t/a", "a")
        os.environ["SLURM_JOB_END_TIME"] = str(int(time.time()) + 5)  # less than TIME_TO_SPARE
        self.addCleanup(os.environ.pop, "SLURM_JOB_END_TIME", None)
        self.assertIn("WARNING", self.job("m__t__run", ["results/m/t/a"])[2])
        written, problems = self.s.collect()
        self.assertEqual(written, 0)
        self.assertIn("m__t__run: not enough time", problems[0])

    def test_the_rule_computes_after_its_command(self):
        calls = []

        def run(input, output, params, wildcards, threads, *others, **named):
            calls.append((threads, others, named))
            self.write(output[0], "made")

        rule = types.SimpleNamespace(name="m__t__run", run_func=run, output=["results/m/t/a"])
        self.assertTrue(self.s.add_to_rule(rule))
        rule.run_func([], ["results/m/t/a"], {}, {}, 3, "resources", log="l")
        self.assertEqual(calls, [(3, ("resources",), {"log": "l"})])
        self.s.collect()
        self.assertEqual(self.s.read_list("results/m/t.md5"), {"t/a": md5("made")})

    def test_a_rule_without_a_command(self):
        self.assertFalse(self.s.add_to_rule(types.SimpleNamespace(name="m", run_func=None, output=[])))

    def test_the_end_of_a_run_says_what_happened(self):
        self.write("results/m/t/a", "a")
        self.job("m__t__run", ["results/m/t/a"])
        self.write("results/.checksums/bad.tsv", "output\tfile\tresults/m/t/b\nerror\tm__t__bad\tdisk full\n")
        said = self.quiet(self.s.at_the_end)[2]
        self.assertIn("in 1 lists", said)
        self.assertIn("m__t__bad: disk full", said)
        self.assertIn("result_checksums.py make", said)

    def test_sizes_for_people(self):
        self.assertEqual([self.s.human(x) for x in (12, 1500, 2_000_000, 3e9, 4e12)], ["12 B", "1.5 KB", "2.0 MB", "3.0 GB", "4.0 TB"])

    def test_which_lists_belong_to_a_folder(self):
        self.write("results/m/t.md5", f"{md5('a')}  t/a\n")
        self.write("results/m/t/reads.md5", f"{md5('a')}  other.fq.gz\n")  # of another program
        self.write("Rreports.md5", f"{md5('a')}  Rreports/a.pdf\n")
        self.assertEqual(self.s.lists_for("results"), ["results/m/t.md5"])
        self.assertEqual(self.s.lists_for("results/m/t/"), ["results/m/t.md5"])
        self.assertEqual(self.s.lists_for("Rreports"), ["Rreports.md5"])
        self.assertEqual(self.s.lists_for("nothing"), [])

    def test_make_and_check(self):
        for name in ("a", "b", "c"):
            self.write(f"results/m/t/{name}", name)
        self.assertEqual(call("result_checksums.py", "check")[0], 2)
        code, out, _ = call("result_checksums.py", "make", "results/m")
        self.assertEqual(code, 0)
        self.assertIn("3 files added, 0 were there", out)
        self.assertEqual(call("result_checksums.py", "check")[0], 0)
        self.write("results/m/t/a", "other")
        os.remove("results/m/t/b")
        self.write("results/m/t/new", "new")
        code, out, _ = call("result_checksums.py", "check", "results")
        self.assertEqual(code, 1)
        for line in ("CHANGED  results/m/t/a", "MISSING  results/m/t/b", "1 files without a checksum", "0 of 1 folders are correct"):
            self.assertIn(line, out)
        self.assertNotIn("results/m/t/c", out)

    def test_functions_behind_the_commands(self):
        self.write("results/m/t/a", "a")
        self.assertEqual(self.quiet(self.s.make, ["results/m/t"], 2)[0], 0)
        self.assertEqual(self.s.read_list("results/m/t.md5"), {"t/a": md5("a")})
        self.assertEqual(self.quiet(self.s.check, ["results"], 2)[0], 0)
        os.rename("results/m/t", "results/m/elsewhere")
        code, out, _ = self.quiet(self.s.check, ["results"], 2)
        self.assertEqual(code, 1)
        self.assertIn("the whole folder, 1 files", out)

    def test_make_refuses_other_folders(self):
        self.write("config/a")
        code, _, err = call("result_checksums.py", "make", "config")
        self.assertEqual(code, 1)
        self.assertIn("isn't a folder in results/", err)
        self.assertIn("Which folders?", call("result_checksums.py", "make")[2])

    def test_collect_by_hand(self):
        self.write("results/m/t/a", "a")
        self.job("m__t__run", ["results/m/t/a"])
        self.assertEqual(call("result_checksums.py", "collect")[:2], (0, "1 lists written\n"))


if __name__ == "__main__":
    unittest.main()
