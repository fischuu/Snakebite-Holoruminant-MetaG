#!/usr/bin/env bash
# Test workflow/scripts/coverm_wide_table.R, which makes the table of one method from CoverM's tables of all libraries,
# on small made-up tables in CoverM's form. Needs R with readr and dplyr, and no container.
#   bash tests/coverm_table/run_test.sh
set -uo pipefail
repo="$(cd "$(dirname "$0")/../.." && pwd)"
script="$repo/workflow/scripts/coverm_wide_table.R"
failures=0
check() {  # <description> <expected> <actual>
    if [ "$2" = "$3" ]; then echo "ok: $1"; else echo "FAILED: $1: expected [$2], got [$3]"; failures=$((failures + 1)); fi
}
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
cd "$work" || exit 1
mkdir genome

# CoverM's form: the sequence, then a column per method in the order of its -m, named "<sample> <method>"
printf 'Genome\tstdin Read Count\tstdin Covered Bases\tstdin Length\tstdin TPM\n'  > genome/s1.L1.tsv
printf 'a1:bin_1\t10\t900\t1000\t250000.5\na1:bin_2\t0\t0\t2000\t0\na2:bin_1\t30\t1500\t3000\t749999.5\n' >> genome/s1.L1.tsv
printf 'Genome\tstdin Read Count\tstdin Covered Bases\tstdin Length\tstdin TPM\n'  > genome/s2.L1.tsv
printf 'a1:bin_1\t1\t90\t1000\t1e6\na1:bin_2\t0\t0\t2000\t0\na2:bin_1\t0\t0\t3000\t0\n' >> genome/s2.L1.tsv
# A table of a library that is no longer in the sample sheet
printf 'Genome\tstdin Read Count\tstdin Covered Bases\tstdin Length\tstdin TPM\na1:bin_1\t7\t7\t7\t7\n' > genome/gone.L1.tsv
methods=count,covered_bases,length,tpm

echo "== One table per method, from the tables that are named"
Rscript --vanilla "$script" count.tsv count $methods genome/s1.L1.tsv genome/s2.L1.tsv > count.log 2>&1
check "it finishes" 0 $?
check "a row per MAG and a column per library, named after the files" "sequence_id s1.L1 s2.L1|a1:bin_1 10 1|a1:bin_2 0 0|a2:bin_1 30 0" "$(tr '\t' ' ' < count.tsv | paste -sd '|' -)"
check "the table of the library that is gone isn't in it" 0 "$(head -n 1 count.tsv | grep -c gone)"
Rscript --vanilla "$script" turned.tsv count $methods genome/s2.L1.tsv genome/s1.L1.tsv > turned.log 2>&1
check "the columns are in the order of the names, however the files are given" "" "$(diff count.tsv turned.tsv)"
Rscript --vanilla "$script" tpm.tsv tpm $methods genome/s1.L1.tsv genome/s2.L1.tsv > tpm.log 2>&1
check "the fourth method is the fourth column of values" "250000.5 1e6|0 0|749999.5 0" "$(tail -n +2 tpm.tsv | cut -f 2- | tr '\t' ' ' | sed 's/1000000/1e6/' | paste -sd '|' -)"
Rscript --vanilla "$script" length.tsv length $methods genome/s2.L1.tsv > length.log 2>&1
check "one library is enough" "sequence_id s2.L1|a1:bin_1 1000|a1:bin_2 2000|a2:bin_1 3000" "$(tr '\t' ' ' < length.tsv | paste -sd '|' -)"

echo "== The row unmapped, which CoverM adds for relative_abundance"
printf 'Genome\tstdin Relative Abundance (%%)\tstdin Read Count\nunmapped\t12.5\tNA\na1:bin_1\t87.5\t10\n' > genome/r1.L1.tsv
printf 'Genome\tstdin Relative Abundance (%%)\tstdin Read Count\nunmapped\t50\tNA\na1:bin_1\t50\t4\n' > genome/r2.L1.tsv
Rscript --vanilla "$script" ra.tsv relative_abundance relative_abundance,count genome/r1.L1.tsv genome/r2.L1.tsv > ra.log 2>&1
check "it stays for relative_abundance" "sequence_id r1.L1 r2.L1|unmapped 12.5 50|a1:bin_1 87.5 50" "$(tr '\t' ' ' < ra.tsv | paste -sd '|' -)"
Rscript --vanilla "$script" ra_count.tsv count relative_abundance,count genome/r1.L1.tsv genome/r2.L1.tsv > ra_count.log 2>&1
check "and is left out for the other methods" "sequence_id r1.L1 r2.L1|a1:bin_1 10 4" "$(tr '\t' ' ' < ra_count.tsv | paste -sd '|' -)"

echo "== Tables that don't have the same sequences are joined by name"
printf 'Genome\tstdin Read Count\tstdin Covered Bases\tstdin Length\tstdin TPM\na2:bin_1\t5\t50\t3000\t1e6\na9:bin_1\t2\t20\t500\t0\n' > genome/s3.L1.tsv
Rscript --vanilla "$script" joined.tsv count $methods genome/s1.L1.tsv genome/s3.L1.tsv > joined.log 2>&1
check "it finishes" 0 $?
check "every sequence has a row, with NA where a library doesn't have it" "sequence_id s1.L1 s3.L1|a1:bin_1 10 NA|a1:bin_2 0 NA|a2:bin_1 30 5|a9:bin_1 NA 2" "$(tr '\t' ' ' < joined.tsv | paste -sd '|' -)"
check "and the log says so" 1 "$(grep -c 'joining by name' joined.log)"

echo "== What must stop it"
Rscript --vanilla "$script" wrong.tsv count count,tpm genome/s1.L1.tsv > wrong.log 2>&1
check "a table with another number of methods" 1 "$([ $? -ne 0 ] && echo 1 || echo 0)"
check "with a message that says what to do" 1 "$(grep -c 'has 5 columns' wrong.log)"
check "and no table" 0 "$(ls wrong.tsv 2> /dev/null | wc -l | tr -d ' ')"
Rscript --vanilla "$script" wrong.tsv mean $methods genome/s1.L1.tsv > wrong.log 2>&1
check "a method that CoverM didn't run with" 1 "$([ $? -ne 0 ] && echo 1 || echo 0)"
Rscript --vanilla "$script" wrong.tsv count $methods genome/s1.L1.tsv genome/nothing.tsv > wrong.log 2>&1
check "a file that doesn't exist" 1 "$([ $? -ne 0 ] && echo 1 || echo 0)"

if [ "$failures" -gt 0 ]; then echo "$failures check(s) failed"; exit 1; fi
echo "All checks passed"
