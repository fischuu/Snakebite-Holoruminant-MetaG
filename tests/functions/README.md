# Tests of the functions

Every function of this pipeline has a test that fails if the function does nothing. These tests take seconds and need no data, no
containers and no cluster, so run them after every change:

```bash
python3 tests/functions/run.py --prove
```

```bash
Rscript tests/functions/run.R --prove
```

The first one is for the functions in `workflow/Snakefile`, the rule files and the Python scripts. It needs pandas, so take the python
of the Snakemake environment. The second one is for the functions of the reports, and needs an R with the packages of the reports. A
pipeline without `workflow/scripts/R/report_helpers.R` doesn't have it.

Without `--prove` they only run the tests and name the functions that no test calls. With it, they also replace one function
after the other by one that does nothing, and at least one test has to notice. A test that calls a function and looks at nothing doesn't
count.

## A new function

Write its test in the same step. A test has an input whose result you know without the function: worked out by hand, from
the documentation of a tool, or from another program. Copying what the function returns into the test proves nothing.

| Where the function is | Where its test goes | How to get it |
|---|---|---|
| `workflow/Snakefile`, `workflow/rules/` | `test_rules.py` | `rules("reads/__functions__.smk", samples=..., config=...)`, with what it uses from the rest of the pipeline |
| `workflow/scripts/*.py` | `test_scripts.py` | `script("name.py")` for one function, `call("name.py", "--option", file)` to run it as a rule does |
| `workflow/scripts/R/report_helpers.R` | `test_report_own.R` | by its name, see the top of `run.R` |

`test_demo.py` tests `workflow/scripts/setup_demo.py`, and it also sets up a project with `demo/` of this pipeline, without the downloads. So it fails
if the demo changes a setting that `config/` doesn't have, or if its sample sheet names a file that `demo/files.tsv` doesn't bring.

Good cases to test: the normal one, the empty one (no bins, no reads), the first and the last of a list, and the input that has to stop with a message.

If a function can't have a test, or not yet, write it into `untested.tsv`: file, function and the reason, with tabs between them. Once it has a
test, the line has to go, so the list only gets shorter.

If a test shows a bug that you don't fix now, keep the test and mark it: `@unittest.expectedFailure` in Python, with what is wrong
in the first line of its docstring, or `known_bug = "what is wrong"` in R. Every run then names the bug, and when it is fixed, the mark has to go.

## Files that are the same in all pipelines

`run.py`, `run.R`, `pipeline.py`, this file, and the tests of the shared functions: `test_shared.py`, `test_report_rules.py`,
`test_result_checksums.py`, `test_demo.py` and `test_report_helpers.R`. They belong to the Snakebite standard, so a change goes to all
pipelines that have them: `sync.py` in `Snakebite-standard` carries it.

## What these tests don't show

They don't run a rule, a tool or a container, and they don't cover the code inside the reports (`.Rmd`), R scripts other than `report_helpers.R`, or
shell scripts. The other tests in `tests/` are for that.
