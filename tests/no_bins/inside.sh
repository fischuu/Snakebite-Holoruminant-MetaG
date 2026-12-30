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
        mag_annotate__dram_mag__fix_scaffolds mag_annotate__dram_mag__distill mag_annotate__proteinortho > run.log 2>&1
}
m=results/mag_annotate

echo "== Two good assemblies, one without bins, and one with short contigs only"
prepare_project good1 good2 empty13 short14
run_pipeline
check "the run succeeds" 0 $?
check "Bakta annotated the good ones" "2 2" "$(wc -l < $m/bakta_mags/bakta_good1.tsv) $(wc -l < $m/bakta_mags/bakta_good1.faa)"
check "without bins: a header, and no proteins" "1 0" "$(wc -l < $m/bakta_mags/bakta_empty13.tsv) $(wc -c < $m/bakta_mags/bakta_empty13.faa | tr -d ' ')"
check "the header has 9 columns" 9 "$(awk -F '\t' '{ print NF }' $m/bakta_mags/bakta_empty13.tsv)"
check "Bakta's log says why" 1 "$(grep -c 'WARNING: this assembly has no bins' $m/bakta_mags/bakta_empty13.run.log)"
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


# MAGScoT ends normally when it has nothing to refine, and with an error only if something else is wrong. The stand-in
# prints what MAGScoT.R prints in each case (read in the script, and seen by running its code on made-up tables).
cat > stubs/Rscript <<'STUB'
#!/usr/bin/env bash
while [ $# -gt 0 ]; do case "$1" in -o) prefix=$2 ;; esac; shift; done
case "$MAGSCOT_DOES" in
    crash) echo "Error in if (nrow(x) > 0) { : argument is of length zero"; echo "Execution halted"; exit 1 ;;
    no_good_bin) echo "No bin surpasses the cutoff of: 0.5"; echo "No bins with score >= 0.5 were found in the dataset." ;;
    one_binner) echo "Only output from one binning alogorithm provided. Skipping merging and refinement. Scoring bins only." ;;
    few_contigs) echo "The number of distinct items in the column 'Contig ID' is smaller than in the column 'Bin ID'."; echo "Aborting execution!" ;;
    wrong_table) echo "Your file x has 2 tab-separated columns."; echo "Aborting execution!" ;;
    bins) printf 'binnew\tcontig\nmagscot_cleanbin_000001\ta1:bin_NA@contig_00000001\n' > "$prefix.refined.contig_to_bin.out"; echo "Refinement lead to a total of 1 bins" ;;
esac
STUB
chmod +x stubs/Rscript
r=results/assemble/magscot/a1
run_magscot() {  # <what the stand-in does> [no_markers]
    prepare_project a1
    mkdir -p $r
    printf 'bin_1\ta1:bin_NA@contig_00000001\tconcoct\n' > $r/contigs_to_bin.tsv
    if [ "${2:-}" = no_markers ]; then : > $r/hmm.tblout; else printf 'a1:bin_NA@contig_00000001_1\tPF00380.20\t1e-30\n' > $r/hmm.tblout; fi
    MAGSCOT_DOES=$1 PATH="$PWD/stubs:$PATH" snakemake -s /pipeline/workflow/Snakefile --configfile config/config.yaml \
        --config pipeline_folder=/pipeline/ --cores 1 --retries 0 $r/magscot.refined.contig_to_bin.out \
        --allowed-rules assemble__magscot__run > run.log 2>&1
}
warnings() { grep -c "^WARNING: .*$1" $r/magscot.log || true; }

echo "== MAGScoT: what counts as an assembly without bins"
run_magscot bins
check "bins: the rule finishes" 0 $?
check "bins: no warning, and the table of MAGScoT stays" "0 2" "$(grep -c '^WARNING' $r/magscot.log || true) $(wc -l < $r/magscot.refined.contig_to_bin.out | tr -d ' ')"
for case in "no_good_bin:found no bin with a score of 0.5 or more" "one_binner:only one binner found bins" "few_contigs:fewer contigs in bins than bins"; do
    run_magscot "${case%%:*}"
    check "${case%%:*}: the rule finishes" 0 $?
    check "${case%%:*}: the log says which case it was" 1 "$(warnings "${case#*:}")"
    check "${case%%:*}: the tables are empty" 0 "$(cat $r/magscot.refined.contig_to_bin.out $r/magscot.refined.out | wc -c | tr -d ' ')"
done
run_magscot crash no_markers
check "no marker gene: the rule finishes without starting MAGScoT" 0 $?
check "no marker gene: the log says so" 1 "$(warnings 'no marker gene of MAGScoT was found')"
run_magscot crash
check "an error of MAGScoT stops the rule" 1 "$([ $? -ne 0 ] && echo 1 || echo 0)"
check "and the log says that it failed, and what to try" "1 1" "$(grep -c 'MAGScoT failed (exit code 1)' $r/magscot.log) $(grep -c 'n_iter=1' $r/magscot.log)"
check "and there are no tables" 0 "$(ls $r/magscot.*.out 2> /dev/null | wc -l | tr -d ' ')"
run_magscot wrong_table
check "a table that MAGScoT doesn't accept stops the rule too" 1 "$([ $? -ne 0 ] && echo 1 || echo 0)"
check "and the log says so" 1 "$(grep -c "MAGScoT didn't accept its input" $r/magscot.log)"

# SemiBin2 stops with an error on an assembly with too few long contigs. The messages of the stand-in are those that
# SemiBin2 2.6.2 printed for an empty assembly, one with three contigs, and one with short contigs only.
cat > stubs/SemiBin2 <<'STUB'
#!/usr/bin/env bash
while [ $# -gt 0 ]; do case "$1" in -o) out=$2 ;; --environment) echo "model of $2" ;; esac; shift; done
case "$SEMIBIN2_DOES" in
    empty) echo "ERROR: x.fa.gz is empty. Please check inputs."; exit 1 ;;
    short) echo "ERROR: Input file x.fa.gz contains 9 contig(s), but all are shorter than 1500 basepair(s)."; exit 1 ;;
    crash) echo "ERROR: something else"; exit 1 ;;
    bins) mkdir -p "$out/output_bins"; printf '>a1:bin_NA@contig_00000001\nACGT\n' | gzip > "$out/output_bins/SemiBin_0.fa.gz"
        chmod 600 "$out/output_bins/SemiBin_0.fa.gz" ;;
esac
STUB
# Binette, which wants one table per binner, and writes a table with nothing but its header if no bin is good enough
cat > stubs/binette <<'STUB'
#!/usr/bin/env bash
while [ $# -gt 0 ]; do
    case "$1" in
        --contig2bin_tables) shift; while [[ "$1" != --* ]]; do echo "table $(basename "$1"): $(paste -sd ';' "$1")"; shift; done; continue ;;
        --outdir) out=$2 ;;
    esac
    shift
done
[ "$BINETTE_DOES" != crash ] || { echo "ERROR"; exit 1; }
mkdir -p "$out/input_bins_quality_reports" "$out/temporary_files"
echo name > "$out/final_bins_quality_reports.tsv"
: > "$out/final_contig_to_bin.tsv"
[ "$BINETTE_DOES" = no_good_bin ] || printf 'a1:bin_NA@contig_00000001\tbinette_bin1\n' > "$out/final_contig_to_bin.tsv"
STUB
# This image has no pigz
printf '#!/usr/bin/env bash\nexec gzip "$@"\n' > stubs/pigz
chmod +x stubs/SemiBin2 stubs/binette stubs/pigz
s2=results/assemble/semibin2
b=results/assemble/binette/a1
run_new() {  # <target> <rules>, with SemiBin2 switched on and Binette as the refiner
    PATH="$PWD/stubs:$PATH" snakemake -s /pipeline/workflow/Snakefile --configfile config/config.yaml \
        --config pipeline_folder=/pipeline/ refiner=binette --cores 1 --retries 0 "$1" --allowed-rules "${@:2}" > run.log 2>&1
}
prepare_binning() {
    prepare_project a1
    python3 - <<'PY'
import re
text = open("config/params.yaml").read()
text, n = re.subn(r'(\n  semibin2:.*?run: )"?False"?', r'\1"True"', text, count=1, flags=re.S)
assert n == 1, "the setting of SemiBin2 isn't where this test expects it"
open("config/params.yaml", "w").write(text)
PY
    mkdir -p results/assemble/metaspades $r resources/databases/checkm2/CheckM2_database
    printf '>a1:bin_NA@contig_00000001\nACGT\n' | gzip > results/assemble/metaspades/a1.fa.gz
    touch resources/databases/checkm2/CheckM2_database/uniref100.KO.1.dmnd $r/prodigal.faa
    for bam in results/assemble/bowtie2/a1.s_a1.L1.mapped.bam; do mkdir -p "$(dirname "$bam")" && touch "$bam"; done
}

echo "== SemiBin2: what counts as an assembly without bins"
for case in empty short; do
    prepare_binning
    SEMIBIN2_DOES=$case run_new $s2/a1 assemble__semibin2__run
    check "$case: the rule finishes" 0 $?
    check "$case: the log says why, and there are no bins" "1 0" "$(grep -c '^WARNING: too few contigs' $s2/a1.log) $(find $s2/a1 -name '*.fa.gz' | wc -l | tr -d ' ')"
done
prepare_binning
SEMIBIN2_DOES=crash run_new $s2/a1 assemble__semibin2__run
check "another error stops the rule" 1 $?
check "and its work folder is gone" 0 "$(find $s2 -name '*.work.*' | wc -l | tr -d ' ')"
prepare_binning
printf 'bin_1\ta1:bin_NA@contig_00000001\tconcoct\n' > $r/contigs_to_bin.tsv
SEMIBIN2_DOES=bins run_new $r/contigs_to_bin.semibin2.tsv assemble__semibin2__run assemble__magscot__add_semibin2
check "bins: both rules finish" 0 $?
check "bins: others may read them too" "-rw-r--r--" "$(ls -l $s2/a1/SemiBin_0.fa.gz | cut -c1-10)"
check "bins: they are added to the table of the other binners" "concoct semibin2" "$(cut -f 3 $r/contigs_to_bin.semibin2.tsv | paste -sd ' ' -)"

echo "== Binette: what counts as an assembly without bins"
run_binette() {  # <what the stand-in does> [the table of the bins]
    prepare_binning
    printf "${2-bin_1\\ta1:bin_NA@contig_00000001\\tsemibin2\\n}" > $r/contigs_to_bin.semibin2.tsv
    BINETTE_DOES=$1 run_new results/assemble/binette/a1.fa.gz assemble__binette__run assemble__binette__label_contigs
}
run_binette bins
check "bins: the rules finish" 0 $?
check "bins: Binette gets the table of a single binner" 1 "$(grep -c $'^table semibin2.tsv: a1:bin_NA@contig_00000001\tbin_1$' $b/binette.log)"
check "bins: the contig has the name of its bin" ">a1:bin_000001@contig_00000001" "$(zcat results/assemble/binette/a1.fa.gz | grep '>')"
run_binette no_good_bin
check "no good bin: the rules finish" 0 $?
check "no good bin: the log says so, and no contig is left" "1 0" "$(grep -c '^WARNING: Binette found no bin that is good enough' $b/binette.log) $(zcat results/assemble/binette/a1.fa.gz | wc -c | tr -d ' ')"
run_binette crash ""
check "no bin of any binner: the rules finish without starting Binette" 0 $?
check "no bin of any binner: the log says so" 1 "$(grep -c '^WARNING: no binner found a bin' $b/binette.log)"
run_binette crash
check "an error of Binette stops the rule" 1 $?

if [ "$failures" -gt 0 ]; then echo "$failures check(s) failed"; tail -40 run.log; exit 1; fi
echo "All checks passed"
