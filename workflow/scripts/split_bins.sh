#!/usr/bin/env bash
# Write every bin of the binned contigs to its own FASTA, the way dRep takes its genomes.
#
#   split_bins.sh <output folder> <assembly>.fa.gz [<assembly>.fa.gz ...]
#
# The contigs are named <assembly>:bin_<number>@contig_<number> (label_binned_contigs.py), and the bin of
# <assembly>.fa.gz goes to <output folder>/<assembly>:bin_<number>.fa. An assembly without bins is an empty file,
# and gives no FASTA. A missing file, or a contig without a bin in its name, stops the script.
set -euo pipefail

if [ "$#" -lt 2 ]; then
    echo "Usage: $0 <output folder> <assembly>.fa.gz [<assembly>.fa.gz ...]" >&2
    exit 1
fi
out_dir=$1
shift
mkdir -p "$out_dir"

for asm in "$@"; do
    if [ ! -f "$asm" ]; then
        echo "ERROR: $asm doesn't exist" >&2
        exit 1
    fi
    asm_id=$(basename "$asm" .fa.gz)

    # The bin is between the colon and the @, so that an assembly called bin_5 isn't taken for one. A bin's contigs
    # don't have to follow each other, so its file is appended to, and only one file is open at a time.
    gzip -dc "$asm" | awk -v outdir="$out_dir" -v asm="$asm_id" '
        /^>/ {
            if (!match($0, /:bin_[0-9]+@/)) {
                print "ERROR: no bin in the name of this contig of " asm ": " $0 > "/dev/stderr"
                failed = 1
                exit 1
            }
            bin = substr($0, RSTART + 1, RLENGTH - 2)
            next_file = outdir "/" asm ":" bin ".fa"
            if (next_file != file) {
                if (file != "") close(file)
                file = next_file
            }
            if (!(bin in seen)) { seen[bin] = 1; bins++ }
            contigs++
        }
        { print >> file }
        END {
            if (!failed) print asm ": " contigs + 0 " contigs in " bins + 0 " bins"
        }
    '
done
echo "All $# assemblies are done"
