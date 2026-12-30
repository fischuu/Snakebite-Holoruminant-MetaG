"""The functions that all Snakebite pipelines share. This file is the same in all of them, as the functions are."""
import contextlib
import io
import re
import tempfile
import types
import unittest
from pathlib import Path

from pipeline import rules

SETS = {
    "small": {"runtime": "30", "mem_mb": "8000", "cpus": "2", "partition": "small", "nvme": ""},
    "medium": {"runtime": 120, "mem_mb": 32000, "cpus": 8, "partition": "small", "nvme": ""},
    "large": {"runtime": 600, "mem_mb": 100000, "cpus": 16, "partition": "large", "nvme": "gres:nvme:100"},
}


def printed(function, *arguments):
    """What a function returns, and what it prints"""
    out = io.StringIO()
    with contextlib.redirect_stdout(out):
        result = function(*arguments)
    return result, out.getvalue()


class Escalation(unittest.TestCase):
    def setUp(self):
        self.f = rules("helpers/__functions__.smk", config={"resource_sets": SETS},
                       ESCALATION_CONFIG={"one__big__run": ["large"], "two__steps__run": ["medium", "large"]})

    def test_order_of_a_listed_rule(self):
        self.assertEqual(self.f.get_escalation_order("two__steps__run"), ["medium", "large"])

    def test_order_of_any_other_rule(self):
        self.assertEqual(self.f.get_escalation_order("not__listed"), ["small", "medium", "large"])

    def test_each_attempt_gets_the_next_set(self):
        memory = self.f.esc("mem_mb", "not__listed")
        self.assertEqual([memory(None, attempt) for attempt in (1, 2, 3)], [8000, 32000, 100000])

    def test_attempts_after_the_last_set_stay_there(self):
        self.assertEqual(self.f.esc("cpus", "two__steps__run")(None, 7), 16)
        self.assertEqual(self.f.esc("cpus", "one__big__run")(None, 2), 16)

    def test_text_in_the_configuration_becomes_numbers(self):
        found = self.f.get_resources(None, 1, "not__listed")
        self.assertEqual({k: found[k] for k in ("runtime", "mem_mb", "cpus", "mem_per_cpu")},
                         {"runtime": 30, "mem_mb": 8000, "cpus": 2, "mem_per_cpu": 4000})
        self.assertEqual((found["partition"], found["nvme"]), ("small", ""))

    def test_the_attempt_is_one_of_the_resources(self):
        if hasattr(self.f, "get_attempt"):
            self.skipTest("The helpers are older than the standard's: the rules take the attempt from get_attempt(), not from esc()")
        self.assertEqual(self.f.esc("attempt", "not__listed")(None, 2), 2)

    def test_the_configuration_itself_stays_as_it_is(self):
        self.f.get_resources(None, 2, "not__listed")
        self.assertNotIn("attempt", SETS["medium"])
        self.assertEqual(SETS["small"]["mem_mb"], "8000")

    def test_a_single_value_without_a_job(self):
        self.assertEqual(self.f.esc_val("partition", "two__steps__run"), "small")
        self.assertEqual(self.f.esc_val("partition", "two__steps__run", 2), "large")


class Configuration(unittest.TestCase):
    def setUp(self):
        self.f = rules("helpers/__functions__.smk")

    def test_a_switch_however_it_is_written(self):
        for on in ("True", "true", True, "yes", "on", " TRUE ", 1):
            self.assertEqual(self.f.switch(on, "copy_dbs"), "True")
        for off in ("False", "false", False, "no", "off", 0):
            self.assertEqual(self.f.switch(off, "copy_dbs"), "False")

    def test_a_switch_that_is_neither_on_nor_off(self):
        for wrong in ("Ture", "", None, "/dev/shm"):
            with self.assertRaisesRegex(ValueError, 'copy_dbs is "' + re.escape(str(wrong)) + '".*"True" or "False"'):
                self.f.switch(wrong, "copy_dbs")

    def test_lines_of_the_escalation_that_do_nothing(self):
        escalation = {"a__b__run": ["small"], "a__b__rnu": ["large"], "a__b": ["medium"], "old__name": ["small"]}
        typo, idle = self.f.escalation_lines_without_effect(escalation, ["a__b__run", "c__d__run"], ["a__b", "all"])
        self.assertRegex(typo, r"doesn't have: a__b__rnu, old__name\. .*default sets")
        self.assertRegex(idle, r"run no command.*: a__b$")
        self.assertEqual(self.f.escalation_lines_without_effect({"a__b__run": ["small"]}, ["a__b__run"], ["a__b"]), [])

    def test_resource_sets_that_the_configuration_lacks(self):
        if not hasattr(self.f, "missing_resource_sets"):
            self.skipTest("The helpers are older than the standard's: a missing resource set stops the first job, not the start")
        escalation = {"a__b__run": ["tiny", "small"], "c__d__run": ["tiny"], "e__f__run": ["small", "huge"]}
        found = self.f.missing_resource_sets(escalation, SETS)
        self.assertRegex(found, r"doesn't have: huge \(for e__f__run\); tiny \(for a__b__run, c__d__run\)\. Add them")
        self.assertIsNone(self.f.missing_resource_sets({"a__b__run": ["small", "large"]}, SETS))
        self.assertIsNone(self.f.missing_resource_sets({}, SETS))

    def test_versions_of_snakemake(self):
        for fine in ("8.0.0", "9.11.8", "9.13.7", "9.14.5", "9.27.1", "10.0.0", "9.14.5+12.g1a2b3c"):
            self.assertIsNone(self.f.refused_snakemake(fine), fine)
        for broken in ("9.14.0", "9.14.2", "9.14.4"):
            self.assertRegex(self.f.refused_snakemake(broken), f"Snakemake {re.escape(broken)}.*issue 3853.*9.14.5")
        self.assertRegex(self.f.refused_snakemake("7.32.4"), "Snakemake 7.32.4.*needs Snakemake 8")


class Version(unittest.TestCase):
    def version(self, changelog):
        with tempfile.TemporaryDirectory() as folder:
            (Path(folder) / "workflow").mkdir()
            if changelog is not None:
                (Path(folder) / "CHANGELOG").write_text(changelog)
            f = rules("Snakefile", workflow=types.SimpleNamespace(basedir=f"{folder}/workflow"))
            return printed(f.get_version_from_changelog)

    def test_the_newest_entry_is_the_version(self):
        text = "# CHANGELOG\n\nVersion 0.6.*:\n-----\n13: Newest\n    12: not an entry\n12: Older\n\nVersion 0.5.*:\n-----\n99: Old\n"
        self.assertEqual(self.version(text), ("0.6.13", ""))

    def test_without_a_version_there_is_a_warning(self):
        for text in ("Nothing here\n", None):
            result, said = self.version(text)
            self.assertEqual(result, "XX.XX")
            self.assertIn("[WARN]", said)


class Debug(unittest.TestCase):
    def test_messages_only_when_asked_for(self):
        self.assertEqual(printed(rules("Snakefile", DEBUG=True).debug, "hello")[1], "[DEBUG] hello\n")
        self.assertEqual(printed(rules("Snakefile", DEBUG=False).debug, "hello")[1], "")


if __name__ == "__main__":
    unittest.main()
