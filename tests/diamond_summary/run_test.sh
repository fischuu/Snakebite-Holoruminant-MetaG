#!/usr/bin/env bash
# Test the tables that workflow/scripts/R/diamond_summary.R makes from DIAMOND's hits, with hits whose counts are
# worked out by hand below. Needs an R with data.table (as in the container of the reports), and takes seconds.
#
#   bash tests/diamond_summary/run_test.sh [Rscript]
set -euo pipefail
repo="$(cd "$(dirname "$0")/../.." && pwd)"
rscript="${1:-Rscript}"
script="$repo/workflow/scripts/R/diamond_summary.R"
work=$(mktemp -d "${TMPDIR:-/tmp}/diamond_summary.XXXXXX")
trap 'rm -rf "$work"' EXIT
failures=0

check() {  # <description> <expected> <actual>
    if [ "$2" = "$3" ]; then
        echo "ok: $1"
    else
        echo "FAILED: $1"
        echo "  expected: $2"
        echo "  got:      $3"
        failures=$((failures + 1))
    fi
}
table() { tr '\t' ' ' < "$1" | tr '\n' ';'; }

# Library A: read r1 has two hits, of which the first has two families. r3 has a part that is a file name.
# Library B has no hit at all, and C has one.
printf 'r1\tp1|GH1|GH2\nr1\tp9|GT9\nr2\tp2|GH1\nr3\tp3|GH2|x.fasta\n' > "$work/A.out"
: > "$work/B.out"
printf 'r1\tp5|GT9\n' > "$work/C.out"

"$rscript" --vanilla "$script" families TRUE "$work/a.tsv" "$work/b.tsv" "$work/C.out" "$work/A.out" "$work/B.out" > "$work/log" 2>&1
check "families, best hit: a hit counts in full for each family, and the files are in the order of their names" \
    "Feature A.out B.out C.out;GH1 2 NA NA;GH2 2 NA NA;GT9 NA NA 1;" "$(table "$work/a.tsv")"
check "families, best hit: a hit is shared among its families, without the file name" \
    "Feature A.out B.out C.out;GH1 1.5 NA NA;GH2 1.5 NA NA;GT9 NA NA 1;" "$(table "$work/b.tsv")"

"$rscript" --vanilla "$script" families FALSE "$work/a.tsv" "$work/b.tsv" "$work"/[ABC].out > "$work/log" 2>&1
check "families, all hits: the second hit of r1 counts too" \
    "Feature A.out B.out C.out;GH1 2 NA NA;GH2 2 NA NA;GT9 1 NA 1;" "$(table "$work/a.tsv")"

"$rscript" --vanilla "$script" whole TRUE "$work/a.tsv" "$work/b.tsv" "$work"/[ABC].out > "$work/log" 2>&1
check "whole: the names count as they are" \
    "Feature A.out B.out C.out;p1|GH1|GH2 1 NA NA;p2|GH1 1 NA NA;p3|GH2|x.fasta 1 NA NA;p5|GT9 NA NA 1;" "$(table "$work/a.tsv")"
check "whole: both tables are the same" "$(table "$work/a.tsv")" "$(table "$work/b.tsv")"

# The scripts before 0.7 stopped with fewer than three files
"$rscript" --vanilla "$script" families TRUE "$work/a.tsv" "$work/b.tsv" "$work/A.out" > "$work/log" 2>&1
check "one file is enough" "Feature A.out;GH1 2;GH2 2;" "$(table "$work/a.tsv")"
"$rscript" --vanilla "$script" families TRUE "$work/a.tsv" "$work/b.tsv" "$work/A.out" "$work/C.out" > "$work/log" 2>&1
check "two files are enough" "Feature A.out C.out;GH1 1.5 NA;GH2 1.5 NA;GT9 NA 1;" "$(table "$work/b.tsv")"

"$rscript" --vanilla "$script" families TRUE "$work/a.tsv" "$work/b.tsv" "$work/B.out" > "$work/log" 2>&1
check "no hit in any file: a table without rows" "Feature B.out;" "$(table "$work/a.tsv")"
check "and a warning in the log" 1 "$(grep -c '^WARNING: none of the 1 files has a hit' "$work/log")"

if "$rscript" --vanilla "$script" sideways TRUE "$work/a.tsv" "$work/b.tsv" "$work/A.out" > "$work/log" 2>&1; then
    check "an unknown way to read the names stops the script" "stops" "runs"
else
    check "an unknown way to read the names stops the script" 1 "$(grep -c 'Usage: diamond_summary.R' "$work/log")"
fi

if [ "$failures" -gt 0 ]; then
    echo "$failures check(s) failed"
    exit 1
fi
echo "All checks passed"
