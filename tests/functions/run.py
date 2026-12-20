#!/usr/bin/env python3
"""Test the functions of this pipeline, one by one. This file is the same in all Snakebite pipelines.

    python3 tests/functions/run.py            run the tests, and name the functions that no test calls
    python3 tests/functions/run.py --prove    also check that the tests notice a function that does nothing

A function counts as tested if a test calls it. That alone says little, as a test can call a function and look at nothing.
So --prove replaces one function after the other by one that does nothing, and runs the tests that call it. At least one of
them has to fail, or the function isn't tested really.

untested.tsv lists the functions that have no test yet, or can't have one: file, function and the reason, with tabs between
them. A function in it that is tested now, or that doesn't exist any more, is an error too, so the list only gets shorter.

A test that shows a bug nobody has fixed yet gets @unittest.expectedFailure, and a first line that says what is wrong. It is
printed as a known bug in every run. Once the bug is fixed, the run fails until the mark is gone.

The functions of the reports are in R, and run.R does the same for them.

Exit code: 0 all fine, 1 a test fails or a function isn't tested. See README.md there for how to write a test.
Needs the python of the Snakemake environment if a test uses pandas.
"""
import argparse
import ast
import importlib.util
import os
import subprocess
import sys
import threading
import unittest
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
sys.dont_write_bytecode = True

import pipeline  # noqa: E402


class Recorder(unittest.TextTestResult):
    """Notes which functions of the pipeline each test calls"""
    def __init__(self, *args, **named):
        super().__init__(*args, **named)
        self.called, self.known, self.inside = {}, pipeline.all_functions(), str(pipeline.ROOT / "workflow") + os.sep

    def startTest(self, test):
        super().startTest(test)

        def note(frame, event, _):
            if event == "call" and frame.f_code.co_filename.startswith(self.inside):
                place = (frame.f_code.co_filename[len(str(pipeline.ROOT)) + 1:], frame.f_code.co_firstlineno)
                if place in self.known:
                    self.called.setdefault(place, set()).add(test.id())

        threading.setprofile(note)
        sys.setprofile(note)

    def stopTest(self, test):
        sys.setprofile(None)
        threading.setprofile(None)
        super().stopTest(test)


def exceptions():
    """{(file, function): reason} from untested.tsv"""
    path, found = HERE / "untested.tsv", {}
    if path.is_file():
        for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
            if line.strip() and not line.startswith("#"):
                parts = line.split("\t")
                if len(parts) != 3 or not parts[2].strip():
                    sys.exit(f"untested.tsv:{number}: needs a file, a function and a reason, with tabs between them")
                if not parts[0].endswith(".R"):  # those are for run.R
                    found[(parts[0], parts[1])] = parts[2]
    return found


def fails(tests, place=None):
    """Does one of the tests fail if the function in this place does nothing? Without a place, no function is changed."""
    done = subprocess.run([sys.executable, "-B", str(HERE / "run.py"), "--only", *sorted(tests)], capture_output=True, text=True,
                          env={**os.environ, "BREAK_FUNCTION": f"{place[0]}:{place[1]}" if place else ""})
    return done.returncode != 0


def hidden():
    """Tests that never run, as a later one in the same file has their name"""
    for path in sorted(HERE.glob("test_*.py")):
        places = [("", ast.parse(path.read_text()).body)]
        places += [(node.name + ".", node.body) for node in places[0][1] if isinstance(node, ast.ClassDef)]
        for within, body in places:
            names = [node.name for node in body if isinstance(node, (ast.ClassDef, ast.FunctionDef))]
            for name in sorted({n for n in names if names.count(n) > 1}):
                yield f"{path.name}: {within}{name} is there twice, and only the last one runs"


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--prove", action="store_true", help="check that the tests notice a function that does nothing")
    ap.add_argument("--only", nargs="+", metavar="TEST", help="only these tests, such as test_shared.Escalation, without the list of functions")
    a = ap.parse_args()

    if importlib.util.find_spec("pandas") is None:
        print("This python has no pandas, so tests that need it fail. Take the one of the Snakemake environment.\n")
    loader = unittest.TestLoader()
    suite = loader.loadTestsFromNames(a.only) if a.only else loader.discover(str(HERE), "test_*.py", str(HERE))
    if a.only:
        sys.exit(not unittest.TextTestRunner(verbosity=0, failfast=True).run(suite).wasSuccessful())
    result = unittest.TextTestRunner(verbosity=1, resultclass=Recorder, buffer=True).run(suite)

    functions, listed = pipeline.all_functions(), exceptions()
    names = {(file, name) for (file, _), name in functions.items()}
    problems = [f"{file}:{line} {name} isn't called by any test" for (file, line), name in functions.items()
                if (file, line) not in result.called and (file, name) not in listed]
    problems += [f"untested.tsv lists {file} {name}, which doesn't exist" for file, name in listed if (file, name) not in names]
    problems += hidden()
    weak = set()
    if a.prove and result.wasSuccessful() and fails(set().union(*result.called.values())):
        problems.append("The tests fail when they run a second time, so --prove can't tell anything")
    elif a.prove and result.wasSuccessful():
        with ThreadPoolExecutor(max_workers=os.cpu_count() or 4) as pool:
            places = sorted(result.called)
            for place, noticed in zip(places, pool.map(lambda p: fails(result.called[p], p), places)):
                if not noticed:
                    weak.add(place)
                    if (place[0], functions[place]) not in listed:
                        problems.append(f"{place[0]}:{place[1]} {functions[place]} can do nothing, and no test notices")
    if a.prove or not listed:
        problems += [f"untested.tsv lists {file} {functions[(file, line)]}, which is tested now" for file, line in sorted(result.called)
                     if (file, functions[(file, line)]) in listed and (file, line) not in weak]
    for problem in problems:
        print(problem)
    tested = len(result.called) - len(weak)
    name = next((p.stem[len("run_"):] for p in pipeline.ROOT.glob("run_*.sh")), pipeline.ROOT.name)
    print(f"\n{name}: {result.testsRun} tests, {tested} of {len(functions)} functions tested"
          + (", and each proven to matter" if a.prove and not problems and result.wasSuccessful() else "") + (f", {len(listed)} listed as untested" if listed else ""))
    for test, _ in result.expectedFailures:
        print(f"Known bug: {test.shortDescription() or test.id()}")
    for test in result.unexpectedSuccesses:
        print(f"Fixed, so take @unittest.expectedFailure away: {test.id()}")
    if result.skipped:
        print(f"{len(result.skipped)} tests were skipped: {result.skipped[0][1]}")
    sys.exit(bool(problems) or not result.wasSuccessful())


if __name__ == "__main__":
    main()
