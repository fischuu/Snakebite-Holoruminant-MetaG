#!/usr/bin/env bash
# Test the bin merging of workflow/scripts/MAGScoT/MAGScoT.R on small made-up bins. The original script crashes in a round
# without overlapping bins ("Join columns in `x` must be present in the data"), and our copy has a line against this.
# Needs R with dplyr, readr and digest, and no container. If optparse or funr is missing, small stand-ins take their place.
#   bash tests/magscot/run_test.sh
set -uo pipefail
repo="$(cd "$(dirname "$0")/../.." && pwd)"
script="$repo/workflow/scripts/MAGScoT/MAGScoT.R"
failures=0
check() {  # <description> <expected> <actual>
    if [ "$2" = "$3" ]; then echo "ok: $1"; else echo "FAILED: $1: expected [$2], got [$3]"; failures=$((failures + 1)); fi
}
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
cd "$work" || exit 1

has() { Rscript --vanilla -e "quit(status = !requireNamespace('$1', quietly = TRUE))" > /dev/null 2>&1; }
stand_in() {  # <package> <exports>, with its R code on stdin
    mkdir -p "src/$1/R" lib
    printf 'Package: %s\nVersion: 0.0.1\nTitle: Stand-In\nDescription: For a test.\nLicense: GPL-3\n' "$1" > "src/$1/DESCRIPTION"
    echo "export($2)" > "src/$1/NAMESPACE"
    cat > "src/$1/R/code.R"
    R CMD INSTALL --no-docs -l lib "src/$1" > "$1.log" 2>&1 || { cat "$1.log"; exit 1; }
    echo "$1 isn't installed, so a stand-in takes its place"
}
has optparse || stand_in optparse 'make_option, OptionParser, parse_args, print_help' <<'R'
make_option <- function(opt_str, type = NULL, action = "store", dest = NULL, default = NULL, ...) {
    long <- sub("^--", "", grep("^--", opt_str, value = TRUE))
    list(long = long, short = grep("^-[^-]", opt_str, value = TRUE), dest = if (is.null(dest)) long else dest,
         type = type, flag = action == "store_true", default = default)
}
OptionParser <- function(option_list) option_list
print_help <- function(parser) invisible()
parse_args <- function(parser, args = commandArgs(TRUE)) {
    opt <- list()
    for (o in parser) if (!is.null(o$default)) opt[[o$dest]] <- o$default
    while (length(args) > 0) {
        key <- sub("=.*", "", args[1])
        hit <- Filter(function(o) key %in% o$short || (startsWith(key, "--") && startsWith(o$long, substring(key, 3))), parser)
        stopifnot(length(hit) == 1)
        o <- hit[[1]]
        if (o$flag) { value <- TRUE; used <- 1 }
        else if (grepl("=", args[1])) { value <- sub("^[^=]*=", "", args[1]); used <- 1 }
        else { value <- args[2]; used <- 2 }
        opt[[o$dest]] <- if (identical(o$type, "double")) as.numeric(value) else value
        args <- args[-seq_len(used)]
    }
    opt
}
R
has funr || stand_in funr get_script_path <<'R'
get_script_path <- function() dirname(sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE)[1]))
R
export R_LIBS="$work/lib${R_LIBS:+:$R_LIBS}"

# One contig per marker gene of the 120 for Bacteria: contig c1 has the first marker, c2 the second, and so on
tail -n +2 "$repo/workflow/scripts/MAGScoT/profiles/gtdb_rel207_bac120_markers.tsv" \
    | awk -v OFS='\t' '{ sub(/[.](HMM|hmm)$/, "", $1); print "c" NR "_1", $1, "1e-30" }' > markers.tsv
bin() { seq "$3" "$4" | awk -v OFS='\t' -v bin="$1" -v binner="$2" '{ print bin, "c" $1, binner }'; }  # <bin> <binner> <first> <last contig>
run() {  # <bins> <options>: the exit code, the number of contigs in refined bins, and the number of those bins
    rm -f out.*
    Rscript --vanilla "$script" -i "$1" --hmm markers.tsv -o out -t 0.5 "${@:2}" > run.log 2>&1
    echo "$? $(tail -n +2 out.refined.contig_to_bin.out 2> /dev/null | awk '{ c++; b[$1] } END { print c + 0, length(b) }')"
}

echo "== No bins that overlap, in the first round"
{ bin A concoct 1 100; bin B metabat2 1 20; bin C maxbin2 21 40; } > one.tsv
check "one candidate, the other bins are too small: the good bin comes out" "0 100 1" "$(run one.tsv --n_iter=1)"
check "and the log says that nothing was merged" 1 "$(grep -c 'no (more) overlaps found' run.log)"
cp out.refined.contig_to_bin.out merged.out
check "the same without merging" "0 100 1" "$(run one.tsv --skip_merge_bins)"
check "with the same table" "" "$(diff merged.out out.refined.contig_to_bin.out)"
{ bin A concoct 1 50; bin B metabat2 51 115; bin C maxbin2 1 10; } > two.tsv
check "two candidates that share nothing: the good bin comes out" "0 65 1" "$(run two.tsv --n_iter=1)"

echo "== Bins that overlap"
{ bin A concoct 1 90; bin B metabat2 11 110; bin C maxbin2 1 5; } > overlap.tsv
check "two bins are merged, and the merged one wins" "0 110 1" "$(run overlap.tsv --n_iter=1)"
check "it is a merged bin" 1 "$(grep -c 'highest scoring bin is: MAGScoT_1_1' run.log)"
check "a second round without overlaps keeps the result of the first" "0 110 1" "$(run overlap.tsv --n_iter=2)"
check "and there was a second round" 1 "$(grep -c 'Bin-Merging iteration:  2' run.log)"

echo "== Four binners, as with SemiBin2"
{ bin A concoct 1 60; bin B metabat2 1 50; bin C maxbin2 1 40; bin D semibin2 1 100; } > four.tsv
check "the best bin comes from the fourth binner, and it wins" "0 100 1" "$(run four.tsv --n_iter=1)"
{ bin A concoct 1 5; bin B metabat2 6 10; bin C maxbin2 1 90; bin D semibin2 11 110; } > four_overlap.tsv
check "a bin of the fourth binner is merged with one of another" "0 110 1" "$(run four_overlap.tsv --n_iter=1)"

if [ "$failures" -gt 0 ]; then echo "$failures check(s) failed"; cat run.log; exit 1; fi
echo "All checks passed"
