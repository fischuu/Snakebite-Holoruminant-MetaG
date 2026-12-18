#!/usr/bin/env bash
# Test that the rules of mag_annotate that work per assembly go on when an assembly has no bins, or only short contigs in
# them: the pipeline's own rules, with stand-ins for Bakta, DRAM and Proteinortho that stop on such input as the real tools
# do. Needs Docker, and takes a few minutes.
#   bash tests/no_bins/run_test.sh [image]      default: the mini cluster of the book, which it builds
set -euo pipefail
repo="$(cd "$(dirname "$0")/../.." && pwd)"
image="${1:-book-minicluster}"
[ $# -gt 0 ] || docker build -q -t book-minicluster "$repo/book/examples/minicluster" > /dev/null
docker run --rm --network none -e USER=tester -e HOME=/tmp -v "$repo:/pipeline:ro" --entrypoint bash "$image" /pipeline/tests/no_bins/inside.sh
