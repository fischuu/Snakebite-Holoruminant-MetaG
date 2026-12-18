#!/usr/bin/env bash
# The part of run_test.sh that runs in the container, as a normal user and without SLURM
set -uo pipefail
export PATH=/opt/snakemake/bin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin PYTHONDONTWRITEBYTECODE=1
scripts=/pipeline/workflow/scripts
failures=0
check() {  # <description> <expected> <actual>
    if [ "$2" = "$3" ]; then echo "ok: $1"; else echo "FAILED: $1: expected [$2], got [$3]"; failures=$((failures + 1)); fi
}
run() { snakemake -s /pipeline/tests/result_checksums/Snakefile --cores 4 "$@" --config scripts=$scripts ${config:-} > run.log 2>&1; }
tool() { python3 $scripts/result_checksums.py "$@" > out.txt 2>&1; }
cd "$(mktemp -d)" || exit 1
echo "== Snakemake $(snakemake --version)"

# A project that was made before there were checksums: the new version must not run anything again
config="checksums=" run
check "a project without checksums is made" "0 0" "$? $(find . -name '*.md5' | wc -l)"
run
check "the new version runs nothing again" 1 "$(grep -c 'Nothing to be done' run.log)"
tool make results Rreports
check "make lists the results of older runs" 0 $?
tool check
check "and they are correct" "0 1" "$? $(grep -c '5 of 5 folders are correct' out.txt)"

rm -rf results Rreports Rreports.md5 .snakemake
run
check "a new project is made" 0 $?
check "one list per tool folder" "Rreports.md5 results/module/files.md5 results/module/mixed.md5 results/module/whole_folder.md5 results/reads.md5" \
    "$(find . -name '*.md5' | sed 's|^\./||' | LC_ALL=C sort | paste -sd ' ' -)"
check "nothing is left of the single jobs" 0 "$(find results/.checksums -type f | wc -l)"
check "parallel jobs of a rule all get into the list" 40 "$(wc -l < results/module/files.md5)"
check "files in a folder are listed, without logs" 5 "$(wc -l < results/module/whole_folder.md5)"
check "no temporary file and no link, but an empty flag file" "mixed/final.txt mixed/flag" "$(awk '{print $2}' results/module/mixed.md5 | paste -sd ' ' -)"
(cd results/module && md5sum -c --quiet ./*.md5) > md5sum.txt 2>&1
check "md5sum accepts the lists" "0 0" "$? $(wc -l < md5sum.txt)"
tool check
check "check accepts them too" "0 1" "$? $(grep -c '5 of 5 folders are correct' out.txt)"
check "and counts no unlisted files" 0 "$(grep -c 'without a checksum' out.txt)"

echo "== A folder with fewer files after a repeated run"
config="bins=3" run --forcerun whole_folder
check "the list has only the new files" "0 3" "$? $(wc -l < results/module/whole_folder.md5)"
tool check; check "and is correct" 0 $?

echo "== A failed job"
run --keep-going "results/module/files/never.txt" results/module/files/7.txt --forcerun files
check "the run fails" 1 $?
check "the failed job isn't listed, the others still are" "0 40" "$(grep -c never results/module/files.md5) $(wc -l < results/module/files.md5)"

echo "== After a transfer"
mkdir copy && cp -r results/module copy/ && cd copy || exit 1
tool check module
check "a good copy is correct" "0 1" "$? $(grep -c '3 of 3 folders are correct' out.txt)"
rm module/files/3.txt; printf 'X' | dd of=module/files/4.txt conv=notrunc 2> /dev/null; : > module/files/5.txt; chmod 000 module/files/6.txt
rm -r module/whole_folder; echo new > module/mixed/added.txt
tool check module
check "damage is found" 1 $?
for text in "MISSING  module/files/3.txt" "CHANGED  module/files/4.txt" "CHANGED  module/files/5.txt" "UNREADABLE (Permission denied)  module/files/6.txt" "module/whole_folder .* MISSING   the whole folder, 3 files" "module/mixed .* OK .* and 1 files without a checksum" "1 of 3 folders are correct"; do
    check "it says: $text" 1 "$(grep -c -- "$text" out.txt)"
done
tool check module/mixed
check "a single folder" "0 1" "$? $(grep -c '1 of 1 folders are correct' out.txt)"
tool check nowhere
check "a folder without a list" 2 $?
cd ..

echo "== Too little time in the SLURM job, and a run that was killed"
SLURM_JOB_END_TIME=$(($(date +%s) + 60)) run --forcerun direct
check "the results stay, and the run succeeds" "0 direct" "$? $(cat results/reads/direct.txt)"
check "but it warns, in the log of the job and at the end (one file here)" 2 "$(grep -c 'WARNING: no checksums for the results of direct: not enough time left' run.log)"
check "and no old checksum is left" 0 "$(find . -maxdepth 2 -name 'reads.md5' | wc -l)"
tool make results/reads
check "make adds them" "0 1" "$? $(wc -l < results/reads.md5)"
mkdir -p results/.checksums
printf 'output\tfile\tresults/reads/late.txt\nfile\td41d8cd98f00b204e9800998ecf8427e\tresults/reads/late.txt\n' > results/.checksums/late.1.tsv; : > results/reads/late.txt
tool check; check "check mentions jobs that aren't in the lists" 1 "$(grep -c "run 'collect' first" out.txt)"
tool collect; tool check
check "collect adds them" "0 2" "$? $(wc -l < results/reads.md5)"

if [ "$failures" -gt 0 ]; then echo "$failures check(s) failed"; exit 1; fi
echo "All checks passed"
