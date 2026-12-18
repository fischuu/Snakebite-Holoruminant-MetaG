#!/usr/bin/env bash
# Test workflow/scripts/result_checksums.py, first with rules that have every kind of output of the pipeline (folders,
# temporary files, flag files, links), then with the pipeline itself on real SLURM. Needs Docker, and takes some minutes.
#   bash tests/result_checksums/run_test.sh [image]
# Without an image, it builds the mini cluster of the book. Another one needs Snakemake in /opt/snakemake and start-cluster.
set -euo pipefail
repo="$(cd "$(dirname "$0")/../.." && pwd)"
image="${1:-book-minicluster}"
[ $# -gt 0 ] || docker build -q -t book-minicluster "$repo/book/examples/minicluster" > /dev/null
docker run --rm --network none --user 1000:1000 -e HOME=/tmp -e USER=tester -v "$repo:/pipeline:ro" \
    --entrypoint bash "$image" /pipeline/tests/result_checksums/inside.sh
docker rm -f checksums-test > /dev/null 2>&1 || true
docker run -d --name checksums-test --hostname localhost --privileged -v "$repo":/pipeline:ro --entrypoint sleep "$image" infinity > /dev/null
trap 'docker rm -f checksums-test > /dev/null 2>&1' EXIT
docker exec checksums-test start-cluster > /dev/null
docker exec checksums-test bash /pipeline/tests/result_checksums/inside_cluster.sh
