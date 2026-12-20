#!/usr/bin/env bash
# Test the Nonpareil rule and its summary on libraries with few reads, with the real tool in its container. The shell
# commands come from the rule itself, and the reads are made up here. Needs Docker and Python, and no data.
set -euo pipefail
repo="$(cd "$(dirname "$0")/../.." && pwd)"
image=$(sed -nE 's/^preprocess:[[:space:]]*"docker:\/\/([^"]+)".*/\1/p' "$repo/config/.docker.yml")
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
work=$(cd "$work" && pwd -P)  # Docker on a Mac wants the real path

python3 "$repo/tests/shell_prefix/prefix.py" > "$work/prefix.sh"
python3 - "$repo/workflow/rules/read_annotate/nonpareil.smk" "$work" <<'PY'
import gzip
import random
import re
import sys
from pathlib import Path
from types import SimpleNamespace as Values

rules, work = Path(sys.argv[1]).read_text(), Path(sys.argv[2])
shell = re.search(r'rule read_annotate__nonpareil__run:.*?shell:\s*"""(.*?)"""', rules, re.S).group(1)
(work / "out").mkdir()
random.seed(1)
genome = "".join(random.choices("ACGT", k=50000))


def library(name, reads, query_reads=1000, cut=False):
    """Write the reads of a library, and the commands that the rule runs on it"""
    records = []
    for i in range(reads):
        start = random.randrange(len(genome) - 100)
        records.append(f"@{name}.{i}\n{genome[start:start + 100]}\n+\n{'I' * 100}\n")
    content = gzip.compress("".join(records).encode())
    (work / f"{name}.lib1_1.fq.gz").write_bytes(content[:len(content) // 2] if cut else content)
    # As Snakemake does it: what shell.prefix() of the Snakefile puts in front of every command, and then the command
    commands = shell.format(
        NONPAREIL="out", threads=2, log=f"out/{name}.lib1.log", params=Values(X=query_reads, tmp="/tmp"),
        input=Values(forward_=f"{name}.lib1_1.fq.gz"), wildcards=Values(sample_id=name, library_id="lib1"),
    )
    (work / f"{name}.sh").write_text((work / "prefix.sh").read_text() + commands)


library("enough", 10000)
library("few", 9999)
library("fewer", 1009)
library("small_x", 9999, query_reads=100)
library("tiny", 999)
library("none", 0)
library("cut", 5000, cut=True)
PY

cat > "$work/inside_container.sh" <<'SH'
export PATH=/opt/conda/envs/hrp_preprocess/bin:/usr/bin:/bin
cd /work
for name in enough few fewer small_x tiny none cut; do
    bash "$name.sh"
    echo $? > "$name.rc"
done
mkdir all_empty
touch out/tiny.lib1.npo out/none.lib1.npo all_empty/tiny.lib1.npo  # touch() of the rule
for folder in out all_empty; do
    Rscript --no-init-file /scripts/nonpareil_summary.R "$folder/nonpareil.tsv" "$folder"/*.npo > "$folder.summary.log" 2>&1
    echo $? > "$folder.rc"
done
SH
docker run --rm --platform linux/amd64 --entrypoint bash -v "$work":/work -v "$repo/workflow/scripts":/scripts:ro \
    "$image" /work/inside_container.sh

failures=0
check() {  # <description> <expected> <actual>
    if [ "$2" = "$3" ]; then
        echo "ok: $1"
    else
        echo "FAILED: $1: expected [$2], got [$3]"
        failures=$((failures + 1))
    fi
}
queries() { sed -nE 's/.*Picking ([0-9]+) random sequences.*/\1/p' "$work/out/$1.lib1.log"; }
warnings() { grep -c '^WARNING' "$work/out/$1.lib1.log" || true; }
has_curve() { if [ -s "$work/out/$1.lib1.npo" ]; then echo yes; else echo no; fi; }

while read -r name reads expected_queries expected_warnings; do
    check "$reads reads: the rule finishes" 0 "$(cat "$work/$name.rc")"
    check "$reads reads: number of query reads" "$expected_queries" "$(queries "$name")"
    check "$reads reads: warnings" "$expected_warnings" "$(warnings "$name")"
    check "$reads reads: there is a curve" yes "$(has_curve "$name")"
done <<'LIBRARIES'
enough 10000 1000 0
few 9999 999 1
fewer 1009 100 1
small_x 9999 100 0
LIBRARIES
for name in tiny none; do
    check "$name: the rule finishes" 0 "$(cat "$work/$name.rc")"
    check "$name: Nonpareil is skipped" "" "$(queries "$name")"
    check "$name: there is a warning" 1 "$(warnings "$name")"
done
check "an incomplete file still stops the rule" failed "$([ "$(cat "$work/cut.rc")" = 0 ] && echo finished || echo failed)"
check "no unpacked reads are left, also not of the failed job" 0 "$(find "$work/out" -name '*.fq' -o -name '*unpacked*' | wc -l | tr -d ' ')"
check "the summary has the libraries with a curve" "enough.lib1 few.lib1 fewer.lib1 small_x.lib1" \
    "$(tail -n +2 "$work/out/nonpareil.tsv" 2>/dev/null | cut -f 1 | xargs)"
check "the summary works if no library has a curve" 0 "$(cat "$work/all_empty.rc")"
check "it then has the same header" "$(head -n 1 "$work/out/nonpareil.tsv" 2>/dev/null)" "$(cat "$work/all_empty/nonpareil.tsv" 2>/dev/null)"

if [ "$failures" -gt 0 ]; then
    echo "$failures check(s) failed"
    exit 1
fi
echo "All checks passed"
