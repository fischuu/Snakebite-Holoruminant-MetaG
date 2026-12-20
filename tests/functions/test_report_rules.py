"""The functions behind the rules of the reports. This file is the same in all pipelines whose reports are per module, as in MetaG."""
import types
import unittest
from pathlib import Path

from pipeline import rules


class Reports(unittest.TestCase):
    def test_a_report_does_not_wait_for_itself(self):
        f = rules("report/__functions__.smk", PIPELINE_REPORT=Path("Rreports"))
        target = types.SimpleNamespace(input=["results/reads/a.txt", Path("Rreports/reads.pdf"), "results/Rreports/reads.pdf"])
        self.assertEqual(f.module_results(target, "reads"), ["results/reads/a.txt", "results/Rreports/reads.pdf"])

    def test_the_report_gets_the_rules_with_a_benchmark(self):
        def rule(name, benchmark, command):
            return types.SimpleNamespace(name=name, benchmark=benchmark, shellcmd=command)
        found = rules("report/__functions__.smk", workflow=types.SimpleNamespace(rules=[
            rule("align__bwa__map", "results/align/{sample}.tsv", "cp x /dev/shm"), rule("align__bwa", None, None),
            rule("helpers__samtools__index", "{prefix}.tsv", "samtools index"), rule("align__bwa__sort", "b.tsv", None),
            rule("aligned__other__run", "c.tsv", "x")])).report_rule_table("align")
        rows = [row.split("|")[:3] for row in found.split(";")]
        self.assertEqual(rows, [["align__bwa__map", "results/align/{sample}.tsv", "1"],
                                ["helpers__samtools__index", "{prefix}.tsv", "0"], ["align__bwa__sort", "b.tsv", "0"]])

    def test_the_constraints_of_wildcards_are_not_in_the_report(self):
        """Snakemake writes them into the pattern, and the report splits the rows at their |"""
        rule = types.SimpleNamespace(name="qc__fastp__run", benchmark="qc/{sample_id,cow01|cow02}.{library_id,L1}.{end}.tsv", shellcmd="")
        self.assertEqual(rules("report/__functions__.smk", workflow=types.SimpleNamespace(rules=[rule])).report_rule_table("qc"),
                         "qc__fastp__run|qc/{sample_id}.{library_id}.{end}.tsv|0")


if __name__ == "__main__":
    unittest.main()
