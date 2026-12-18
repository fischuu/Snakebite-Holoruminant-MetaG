#!/usr/bin/env bash
# The part of run_test.sh that runs in the container
set -uo pipefail
export PATH=/opt/snakemake/bin:/usr/local/bin:/usr/bin:/bin PYTHONDONTWRITEBYTECODE=1
failures=0
check() {  # <description> <expected> <actual>
    if [ "$2" = "$3" ]; then echo "ok: $1"; else echo "FAILED: $1: expected [$2], got [$3]"; failures=$((failures + 1)); fi
}
cd "$(mktemp -d)" || exit 1

# Stand-ins, which stop where the real tools do: Bakta 1.9.3 without contigs, DRAM 1.5.0 without a contig of 2500 bp, or
# with an empty table, and Proteinortho 6.3.1 with fewer than two files. An empty protein file would be a mistake too.
mkdir stubs
cat > stubs/bakta <<'STUB'
#!/usr/bin/env bash
for last in "$@"; do :; done
while [ $# -gt 0 ]; do case "$1" in --output) out=$2 ;; --prefix) prefix=$2 ;; esac; shift; done
[ "$(zcat "$last" | grep -c '^>')" -gt 0 ] || { echo "Error: input file contains no valid contigs."; exit 1; }
printf '#Sequence Id\tType\nc1\tcds\n' > "$out/$prefix.tsv"
printf '>p1\nMA\n' > "$out/$prefix.faa"
STUB
cat > stubs/DRAM.py <<'STUB'
#!/usr/bin/env bash
action=$1; shift
while [ $# -gt 0 ]; do case "$1" in -i) in=$2 ;; -o) out=$2 ;; --min_contig_size) min=$2 ;; esac; shift; done
if [ "$action" = annotate ]; then
    zcat "$in" | awk -v m="$min" '/^>/ { next } length($0) >= m { found = 1 } END { exit !found }' \
        || { echo "ValueError: No objects to concatenate"; exit 1; }
    mkdir "$out" && printf '\tfasta\tscaffold\nasm@c1_1\tx\tc1\n' > "$out/annotations.tsv"
else
    [ -s "$in" ] || { echo "pandas.errors.EmptyDataError: No columns to parse from file"; exit 1; }
    mkdir "$out" && echo stats > "$out/genome_stats.tsv" && echo x > "$out/metabolism_summary.xlsx" && echo x > "$out/product.tsv"
fi
STUB
cat > stubs/proteinortho <<'STUB'
#!/usr/bin/env bash
n=0
for file in "$@"; do case "$file" in -*) continue ;; esac; [ -s "$file" ] || { echo "empty file $file"; exit 1; }; n=$((n + 1)); done
[ "$n" -ge 2 ] || { echo "I need at least two files to compare something!"; exit 1; }
printf '# Species\tGenes\tAlg.-Conn.\n%s\t2\t1\n' "$n" > proteinortho.proteinortho.tsv
STUB
chmod +x stubs/*

contig() { printf '>%s\n' "$1"; head -c "$2" /dev/zero | tr '\0' 'A'; echo; }
prepare_project() {  # the assemblies, separated by spaces: good*, empty* and short* ones
    rm -rf config results resources .snakemake
    cp -r /pipeline/config . && mkdir -p results/assemble/magscot
    printf 'sample_id\tlibrary_id\tforward_filename\treverse_filename\tforward_adapter\treverse_adapter\tassembly_ids\n' > config/samples.tsv
    for assembly in "$@"; do
        printf 's_%s\tL1\t%s_1.gz\t%s_2.gz\tA\tC\t%s\n' "$assembly" "$assembly" "$assembly" "$assembly" >> config/samples.tsv
        case "$assembly" in
            good*) { contig a 1000; contig b 3000; } ;;
            short*) { contig a 1000; contig b 2499; } ;;
            empty*) : ;;
        esac | gzip > "results/assemble/magscot/$assembly.fa.gz"
    done
    mkdir -p resources/databases/dram/20240524
}
run_pipeline() {  # only the rules tested here, as the results before them are made up
    PATH="$PWD/stubs:$PATH" snakemake -s /pipeline/workflow/Snakefile --configfile config/config.yaml --config pipeline_folder=/pipeline/ \
        --cores 4 --retries 0 --keep-going mag_annotate__bakta_mags mag_annotate__dram_mags mag_annotate__proteinortho \
        --allowed-rules mag_annotate__bakta_mags mag_annotate__bakta_mags__run mag_annotate__dram_mags mag_annotate__dram_mag__annotate \
        mag_annotate__fix_dram_mag_annotations_scaffold mag_annotate__dram_mag__distill mag_annotate__proteinortho > run.log 2>&1
}
m=results/mag_annotate

echo "== Two good assemblies, one without bins, and one with short contigs only"
prepare_project good1 good2 empty13 short14
run_pipeline
check "the run succeeds" 0 $?
check "Bakta annotated the good ones" "2 2" "$(wc -l < $m/bakta_mags/bakta_good1.tsv) $(wc -l < $m/bakta_mags/bakta_good1.faa)"
check "without bins: a header, and no proteins" "1 0" "$(wc -l < $m/bakta_mags/bakta_empty13.tsv) $(wc -c < $m/bakta_mags/bakta_empty13.faa | tr -d ' ')"
check "the header has 9 columns" 9 "$(awk -F '\t' '{ print NF }' $m/bakta_mags/bakta_empty13.tsv)"
check "Bakta's log says why" 1 "$(grep -c 'WARNING: this assembly has no bins' $m/bakta_mags/bakta_empty13.log)"
check "Bakta also annotates short contigs" 2 "$(wc -l < $m/bakta_mags/bakta_short14.faa)"
check "DRAM summarized the good ones" "stats stats" "$(cat $m/dram_mags/good1/genome_stats.tsv $m/dram_mags/good2/genome_stats.tsv | paste -sd ' ' -)"
check "DRAM skipped the others" "0 0" "$(wc -c < $m/dram_mags/empty13/genome_stats.tsv | tr -d ' ') $(wc -c < $m/dram_mags/short14/genome_stats.tsv | tr -d ' ')"
check "DRAM's logs say why" 2 "$(cat $m/dram_mags/*/annotate_*.log | grep -c 'WARNING: .* has no contig of 2500 bp or more')"
check "Proteinortho compared the three with proteins" 3 "$(tail -n 1 $m/proteinortho/proteinortho.proteinortho.tsv | cut -f 1)"
check "and its log names the one left out" 1 "$(grep -c 'WARNING: .*bakta_empty13.faa has no proteins' $m/proteinortho/proteinortho.log)"

echo "== Only one assembly with proteins"
prepare_project good1 empty13
run_pipeline
check "the run succeeds" 0 $?
check "Proteinortho's table has only the header" "# Species" "$(cut -f 1 $m/proteinortho/proteinortho.proteinortho.tsv)"
check "and the log says why" 1 "$(grep -c '1 assemblies have proteins, and Proteinortho needs at least 2' $m/proteinortho/proteinortho.log)"

echo "== A damaged file must still stop the run, and not count as an assembly without bins"
prepare_project good1 good2
head -c 30 results/assemble/magscot/good2.fa.gz > cut && mv cut results/assemble/magscot/good2.fa.gz
run_pipeline
check "the run fails" 1 $?
check "no results of the damaged assembly" 0 "$(find $m -name '*good2.tsv' -o -path '*good2/genome_stats.tsv' | wc -l | tr -d ' ')"

if [ "$failures" -gt 0 ]; then echo "$failures check(s) failed"; tail -40 run.log; exit 1; fi
echo "All checks passed"
