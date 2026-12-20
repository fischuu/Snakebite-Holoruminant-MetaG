#!/usr/bin/env bash
# Test the shell functions that the Snakefile puts in front of every rule's command (shell.prefix): the folder of a
# job's own that is removed however the job ends (job_tmp), the copy of a database to fast storage (stage_database),
# and the log of a failed attempt. Needs Docker, as the functions use GNU tools (du -b, df --output), and takes
# seconds once the image is built. No data is needed.
set -euo pipefail
repo="$(cd "$(dirname "$0")/../.." && pwd)"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
work=$(cd "$work" && pwd -P)  # Docker on a Mac wants the real path
python3 "$repo/tests/shell_prefix/prefix.py" > "$work/prefix.sh"
cp "$repo/tests/shell_prefix/inside_container.sh" "$work/"
docker build -q -t book-minicluster "$repo/book/examples/minicluster" > /dev/null
docker run --rm -v "$work":/t:ro --entrypoint bash book-minicluster /t/inside_container.sh
