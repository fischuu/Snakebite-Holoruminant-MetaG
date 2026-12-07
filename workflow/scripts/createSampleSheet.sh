#!/bin/bash
# Creates config/samples.tsv from the paired read files in reads/. Run it in the project folder.
#
# Usage: bash createSampleSheet.sh [-e ENDING] [-1 FORWARD_MARKER -2 REVERSE_MARKER]
#   -e, --ending ENDING    file ending of the read files, with or without the dot (default: fastq.gz),
#                          e.g. fq.gz, fastq or fq
#   -1, --forward MARKER   the part of the name that marks forward reads, e.g. _1_subset
#   -2, --reverse MARKER   the part of the name that marks reverse reads, e.g. _2_subset
#   -h, --help             show this help
#
# Without -1 and -2, these markers are recognised, in this order (forward, then reverse):
#   _R1_  _R2_   Illumina:       S1_R1_001.fastq.gz   S1_R2_001.fastq.gz
#   _R1.  _R2.                   S1_R1.fq.gz          S1_R2.fq.gz
#   .R1.  .R2.                   S1.R1.fq.gz          S1.R2.fq.gz
#   _1.   _2.    ENA/SRA:        ERR123_1.fastq.gz    ERR123_2.fastq.gz
# The reverse file is the forward file's name with the last forward marker replaced by the reverse one.
# The sample name is the part before that marker; for Illumina names (_R1_), an S-number and lane
# after it are dropped, so A_S1_L001_R1_001.fastq.gz is sample A. Several lanes of a sample have to
# be joined first (concatenateFiles.sh), as the pipeline refuses a sample listed twice.

# File ending of the read files
ending="fastq.gz"
forward_tag=""
reverse_tag=""

needs_value() {
    if [[ -z "${2:-}" ]]; then
        echo "Option $1 needs a value (see bash createSampleSheet.sh --help)" >&2
        exit 1
    fi
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        -e|--ending) needs_value "$1" "${2:-}"; ending="$2"; shift 2 ;;
        --ending=*) ending="${1#*=}"; shift ;;
        -1|--forward) needs_value "$1" "${2:-}"; forward_tag="$2"; shift 2 ;;
        --forward=*) forward_tag="${1#*=}"; shift ;;
        -2|--reverse) needs_value "$1" "${2:-}"; reverse_tag="$2"; shift 2 ;;
        --reverse=*) reverse_tag="${1#*=}"; shift ;;
        -h|--help) sed -n '2,/^$/p' "$0" | sed -e 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "Unknown option: $1 (see bash createSampleSheet.sh --help)" >&2; exit 1 ;;
    esac
done
ending="${ending#.}"   # -e .fq.gz works too

if [[ -n "$forward_tag" || -n "$reverse_tag" ]]; then
    if [[ -z "$forward_tag" || -z "$reverse_tag" ]]; then
        echo "Give both markers, -1 for forward and -2 for reverse reads" >&2
        exit 1
    fi
    tag_pairs="${forward_tag}|${reverse_tag}"
else
    tag_pairs="_R1_|_R2_ _R1.|_R2. .R1.|.R2. _1.|_2."
fi

# Directory containing the read files
fastq_path="reads/"

# Output file for the samplesheet
output="config/samples.tsv"

# Adapters
forward_adapter="CTGTCTCTTATACACATCTCCGAGCCCACGAGAC"
reverse_adapter="CTGTCTCTTATACACATCTGACGCTGCCGACGA"

# Initialize the samplesheet with headers
echo -e "sample_id\tlibrary_id\tforward_filename\treverse_filename\tforward_adapter\treverse_adapter\tassembly_ids" > $output

echo "Looking for files in ${fastq_path} ending in .${ending}..."

found_files=0
unmatched=0
samples=""
for file in "${fastq_path}"*."${ending}"; do
    [[ -f "$file" ]] || continue
    name=$(basename "$file")

    # Which forward marker does the name carry? Names with a reverse marker are found from their forward file.
    forward=""
    reverse=""
    for pair in $tag_pairs; do
        if [[ "$name" == *"${pair%%|*}"* ]]; then
            forward="${pair%%|*}"
            reverse="${pair#*|}"
            break
        fi
    done
    if [[ -z "$forward" ]]; then
        is_reverse=0
        for pair in $tag_pairs; do
            [[ "$name" == *"${pair#*|}"* ]] && is_reverse=1
        done
        [[ $is_reverse -eq 1 ]] || unmatched=$((unmatched + 1))
        continue
    fi
    found_files=1

    # The reverse file: the last forward marker replaced by the reverse one
    before="${name%"$forward"*}"
    after="${name##*"$forward"}"
    reverse_file="${fastq_path}${before}${reverse}${after}"
    forward_file="${fastq_path}${name}"

    # Sample name: the part before the marker; Illumina's S-number and lane dropped
    sample_id="$before"
    if [[ "$forward" == "_R1_" ]]; then
        sample_id=$(echo "$sample_id" | sed -E 's/_S[0-9]+(_L[0-9]+)?$//')
    fi

    if [[ -f "$reverse_file" ]]; then
        echo "Processing sample: $sample_id"
        echo -e "$sample_id\tlib1\t$forward_file\t$reverse_file\t$forward_adapter\t$reverse_adapter\t$sample_id" >> $output
        samples="${samples}${sample_id}"$'\n'
    else
        echo "Reverse file not found for sample: $sample_id (Expected: $reverse_file)"
    fi
done

if [[ $found_files -eq 0 ]]; then
    echo "No forward read files found in ${fastq_path} ending in .${ending}"
    echo "If your files end differently, give the ending with -e, such as: bash createSampleSheet.sh -e fq.gz"
    echo "If they are marked differently, give the markers with -1 and -2, such as: -1 _1_subset -2 _2_subset"
fi
if [[ $unmatched -gt 0 ]]; then
    echo "Left out: $unmatched file(s) ending in .${ending} without any of the markers; give the markers with -1 and -2"
fi
duplicates=$(printf '%s' "$samples" | sort | uniq -d)
if [[ -n "$duplicates" ]]; then
    echo "Warning: these samples appear more than once, e.g. as several lanes; join the lanes first" \
        "(concatenateFiles.sh), as the pipeline refuses a sample listed twice:" $duplicates
fi

echo "Samplesheet created: $output"
