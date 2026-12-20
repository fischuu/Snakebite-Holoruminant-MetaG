#!/usr/bin/env bash
# Cut a FASTA into files with a fixed number of sequences each.
#
#   cutProdigal.sh <sequences per file> <prefix of the files> <fasta>
#
# The files are <prefix>.<number of their first sequence, 7 digits>: <prefix>.0000001, then with 1000 sequences per
# file <prefix>.0001001, and so on. An empty FASTA gives no file.
set -euo pipefail

if [ "$#" -ne 3 ]; then
    echo "Usage: $0 <sequences per file> <prefix of the files> <fasta>" >&2
    exit 1
fi

awk -v size="$1" -v pre="$2" -v pad=7 '
    /^>/ { n++; if (n % size == 1 || size == 1) { if (fname != "") close(fname); fname = sprintf("%s.%0" pad "d", pre, n) } }
    { print >> fname }
    END { print n + 0 " sequences" > "/dev/stderr" }
' "$3"
