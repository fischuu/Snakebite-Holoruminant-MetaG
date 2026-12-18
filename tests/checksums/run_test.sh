#!/usr/bin/env bash
# Test resources/checksums/: build the checksum lists of test downloads from a local web server (which drops the
# connection once, so the download has to continue), unpack them as a user would, check them, break them in every way
# the check should find, and repair them with the commands that the check prints. Runs in a Linux container with
# Python 3.6, the oldest version the scripts support, as a normal user (root may read any file). Needs Docker.
#   bash tests/checksums/run_test.sh [image]          default image: python:3.6-slim
set -euo pipefail
repo="$(cd "$(dirname "$0")/../.." && pwd)"
image="${1:-python:3.6-slim}"

# downloads.tsv must list the same addresses as the installation instructions, apart from the example reads
python3 - "$repo" <<'PY'
import re, sys
repo = sys.argv[1]
docs = set(re.findall(r"wget (https://\S+)", open(repo + "/docs/02-Installation.md").read()))
docs = {url for url in docs if not url.endswith(".reads.tar.gz")}
listed = {line.split("\t")[0] for line in open(repo + "/resources/checksums/downloads.tsv") if line.strip() and not line.startswith("#")}
if docs != listed:
    sys.exit("downloads.tsv and docs/02-Installation.md differ. Only in the docs: %s. Only in downloads.tsv: %s"
             % (sorted(docs - listed), sorted(listed - docs)))
print("ok    downloads.tsv has the %d addresses of docs/02-Installation.md" % len(listed))
PY

docker run --rm --network none --user "$(id -u):$(id -g)" -e HOME=/tmp -v "$repo:/pipeline:ro" \
    --entrypoint bash "$image" /pipeline/tests/checksums/inside.sh
