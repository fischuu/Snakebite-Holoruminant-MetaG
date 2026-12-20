#!/usr/bin/env bash
# The table that NCycProfiler wants with -si: the name of each file of reads and its number of reads, with a tab between.
#
#   prepare_ncyc_inputs.sh <output.tsv> <file type> <file> [<file> ...]
#
# <file type> is the ending of the files, which is not part of the name: fq.gz, fastq.gz, fq, fastq, fa or fasta.
set -euo pipefail

if [ "$#" -lt 3 ]; then
    echo "Usage: $0 <output.tsv> <file type> <file> [<file> ...]" >&2
    echo "File types: fq.gz, fastq.gz, fq, fastq, fa, fasta" >&2
    exit 1
fi
out=$1
type=$2
shift 2

case "$type" in
    fq.gz | fastq.gz | fq | fastq | fa | fasta) ;;
    *)
        echo "Unsupported file type: $type" >&2
        exit 1
        ;;
esac

: > "$out"
for file in "$@"; do
    case "$type" in
        fq.gz | fastq.gz) reads=$(($(gzip -cd "$file" | wc -l) / 4)) ;;
        fq | fastq) reads=$(($(wc -l < "$file") / 4)) ;;
        fa | fasta) reads=$(grep -c "^>" "$file" || true) ;;
    esac
    printf '%s\t%s\n' "$(basename "$file" ".$type")" "$reads" >> "$out"
done
echo "Wrote $# lines to $out"
