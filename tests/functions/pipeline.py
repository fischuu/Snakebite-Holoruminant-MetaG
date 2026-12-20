"""Gives the tests the functions of this pipeline, without Snakemake. This file is the same in all Snakebite pipelines.

    from pipeline import call, rules, script, wildcards

    helpers = rules("helpers/__functions__.smk", config={...}, ESCALATION_CONFIG={...})
    helpers.esc("cpus", "reads__link")(None, 1)

    table = script("contig_ids.py")                       a script as a module, so that each function can be called
    code, out, err = call("contig_ids.py", "a1", fasta)   a script as a rule calls it, with its arguments

A rule file isn't Python, so rules() takes only the functions out of it, as they are written there. What they use from the
rest of the pipeline, such as `config` or `samples`, is given by the test. `take` names constants to take from the file too.

Only the Python standard library is used. Functions that work on the sample sheet need pandas, which Snakemake comes with.
"""
import ast
import contextlib
import importlib.abc
import importlib.util
import io
import os
import re
import sys
import types
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SCRIPTS = ROOT / "workflow/scripts"
BROKEN = os.environ.get("BREAK_FUNCTION", "")  # <file>:<line>, set by run.py --prove


def wildcards(**values):
    """What Snakemake gives to an input function"""
    return types.SimpleNamespace(**values)


# ---- Reading the functions ---------------------------------------------------------------------------------------------

def statements(path):
    """The top-level functions and assignments of a Snakemake file as (line, name, text)"""
    lines = Path(path).read_text(encoding="utf-8").splitlines(keepends=True)
    number = 0
    while number < len(lines):
        head = re.match(r"(?:def (\w+)\(|(\w+)\s*=(?!=))", lines[number])
        if not head:
            number += 1
            continue
        end = number + 1
        while end <= len(lines):
            # A statement can only end before a line that isn't indented, and only if it is complete there
            if end == len(lines) or re.match(r"\S", lines[end]):
                try:
                    ast.parse("".join(lines[number:end]))
                    break
                except SyntaxError:
                    pass
            end += 1
        if end > len(lines):
            raise SyntaxError(f"{path}:{number + 1}: can't read {lines[number].strip()}")
        yield number + 1, head[1] or head[2], "".join(lines[number:end])
        number = end


def first_line(node):
    return min([node.lineno] + [d.lineno for d in node.decorator_list])


def functions_in(tree, prefix=""):
    """Every function in some code, with its name and its syntax tree: also methods, and functions in functions"""
    for node in ast.iter_child_nodes(tree):
        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
            yield prefix + node.name, node
            yield from functions_in(node, f"{prefix}{node.name}.")
        else:
            yield from functions_in(node, f"{prefix}{node.name}." if isinstance(node, ast.ClassDef) else prefix)


def parse(path, text=None, line=1):
    """The syntax tree with the real line numbers. One function does nothing in it, if run.py asked for that."""
    tree = ast.parse(Path(path).read_text(encoding="utf-8") if text is None else text, str(path))
    ast.increment_lineno(tree, line - 1)
    for _, node in functions_in(tree):
        if BROKEN == f"{Path(path).relative_to(ROOT)}:{first_line(node)}":
            node.body = [ast.copy_location(ast.Return(value=None), node.body[0])]
            ast.fix_missing_locations(node)
    return tree


def all_functions():
    """{(file, line): name} of all Python functions of the pipeline"""
    found = {}
    for path in [ROOT / "workflow/Snakefile", *sorted((ROOT / "workflow").rglob("*.smk"))]:
        for line, _, text in statements(path):
            for name, node in functions_in(parse(path, text, line)):
                found[(str(path.relative_to(ROOT)), first_line(node))] = name
    for path in sorted(SCRIPTS.rglob("*.py")):
        for name, node in functions_in(parse(path)):
            found[(str(path.relative_to(ROOT)), first_line(node))] = name
    return found


# ---- For the tests -----------------------------------------------------------------------------------------------------

def rules(path, take=(), **names):
    """The functions of workflow/rules/<path>, or of workflow/Snakefile. names: what they find in the pipeline."""
    file = ROOT / "workflow" / path if path == "Snakefile" else ROOT / "workflow/rules" / path
    space = {"os": os, "re": re, "sys": sys, "Path": Path, **names}
    missing = set(take)
    for line, name, text in statements(file):
        if text.startswith("def ") or name in take:
            exec(compile(parse(file, text, line), str(file), "exec"), space)
            missing.discard(name)
    if missing:
        raise NameError(f"{path} has no {', '.join(sorted(missing))}")
    return Names(space)


class Names:
    """The names that some functions see, as attributes. A test can change them too."""
    def __init__(self, space):
        object.__setattr__(self, "space", space)

    def __getattr__(self, name):
        try:
            return self.space[name]
        except KeyError:
            raise AttributeError(name) from None

    def __setattr__(self, name, value):
        self.space[name] = value


class ScriptLoader(importlib.abc.Loader):
    """Loads a script from its source each time, without leaving a __pycache__ in the pipeline"""
    def __init__(self, path):
        self.path = path

    def exec_module(self, module):
        exec(compile(parse(self.path), str(self.path), "exec"), module.__dict__)


class ScriptFinder(importlib.abc.MetaPathFinder):
    """Scripts that import another script of the pipeline get it in the same way"""
    def find_spec(self, name, path=None, target=None):
        file = SCRIPTS / f"{name}.py"
        if "." not in name and file.is_file():
            return importlib.util.spec_from_file_location(name, file, loader=ScriptLoader(file))


if not any(type(f).__name__ == "ScriptFinder" for f in sys.meta_path):
    sys.meta_path.insert(0, ScriptFinder())


def script(path, name=None):
    """workflow/scripts/<path> as a module"""
    file = SCRIPTS / path
    spec = importlib.util.spec_from_file_location(name or file.stem, file, loader=ScriptLoader(file))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def call(path, *arguments, stdin="", folder=None):
    """Run workflow/scripts/<path> with arguments, as a rule does. Returns its exit code, and what it printed."""
    out, err, before = io.TextIOWrapper(io.BytesIO(), "utf-8"), io.StringIO(), (sys.argv, sys.stdin, os.getcwd())
    code = 0
    try:
        sys.argv, sys.stdin = [str(SCRIPTS / path), *map(str, arguments)], io.StringIO(stdin)
        if folder:
            os.chdir(folder)
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            script(path, "__main__")
    except SystemExit as stop:
        if isinstance(stop.code, str):
            err.write(stop.code + "\n")
        code = 1 if isinstance(stop.code, str) else stop.code or 0
    finally:
        sys.argv, sys.stdin = before[:2]
        os.chdir(before[2])
    out.flush()
    return code, out.buffer.getvalue().decode(), err.getvalue()
