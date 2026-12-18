#!/usr/bin/env bash
# The part of run_test.sh that runs in the container
set -euo pipefail
pipeline=/pipeline/resources/checksums
# In a folder of the container: a folder shared from macOS ignores chmod, which the test needs
cd "$(mktemp -d)"
failures=0
expect() {  # expect <description> <exit code wanted> <command...>
    local description=$1 wanted=$2 code=0
    shift 2
    "$@" > out.txt 2>&1 || code=$?
    if [ "$code" -eq "$wanted" ]; then echo "ok    $description"; else
        echo "FAIL  $description: exit code $code, wanted $wanted"; sed 's/^/      /' out.txt; failures=$((failures + 1)); fi
}
contains() {  # contains <description> <text>
    if grep -qF -- "$2" out.txt; then echo "ok    $1"; else echo "FAIL  $1: no '$2' in"; sed 's/^/      /' out.txt; failures=$((failures + 1)); fi
}

# Two archives and a plain file, made with GNU tar, as the official ones. The first has its names with ./ in front,
# a file of 30 MB, an empty folder, a symbolic and a hard link, and a name with a space.
mkdir -p src/a/testdb/sub/deeper src/a/testdb/empty src/b/otherdb served
python3 - <<'PY'
import os, random
random.seed(1)
for i in range(500):
    with open("src/a/testdb/sub/file_%03d.txt" % i, "w") as f:
        f.write("content %d\n" % i * (i % 7 + 1))
with open("src/a/testdb/big.bin", "wb") as f:
    f.write(bytes(random.getrandbits(8) for _ in range(1 << 16)) * 480)
with open("src/a/testdb/sub/deeper/with space.txt", "w") as f:
    f.write("a name with a space\n")
for i in range(20):
    with open("src/b/otherdb/part_%02d.dat" % i, "w") as f:
        f.write("other %d\n" % i)
with open("served/2099_proteins.dmnd", "wb") as f:
    f.write(b"plain file download\n" * 1000)
PY
ln -s sub/file_001.txt src/a/testdb/link_to_file
ln src/a/testdb/sub/file_002.txt src/a/testdb/hardlink
(cd src/a && tar -czf ../../served/2099.01.01.testdb_drop.tar.gz ./testdb)
(cd src/b && tar -czf ../../served/2099.01.01.otherdb.tar.gz otherdb)
python3 /pipeline/tests/checksums/serve.py served 8765 &
server=$!
trap 'kill $server 2> /dev/null || true' EXIT
sleep 1
mkdir -p lists
printf '# url\tfolder\nhttp://127.0.0.1:8765/2099.01.01.testdb_drop.tar.gz\tdatabases\nhttp://127.0.0.1:8765/2099.01.01.otherdb.tar.gz\t.\nhttp://127.0.0.1:8765/2099_proteins.dmnd\tdatabases/plain\n' > downloads.tsv
options="--downloads downloads.tsv --lists lists"

expect "build the lists" 0 python3 $pipeline/build_checksums.py $options --jobs 2
contains "the dropped connection was continued" "connection problem at"
expect "skip lists that exist" 0 python3 $pipeline/build_checksums.py $options
contains "existing lists are skipped" "list exists, skipped"

# The lists must agree with md5sum, of the download and of every file
python3 - <<'PY' > out.txt 2>&1 && echo "ok    the lists agree with md5sum and tar" || { echo "FAIL  lists"; cat out.txt; exit 1; }
import gzip, hashlib, subprocess
def md5(path): return hashlib.md5(open(path, "rb").read()).hexdigest()
header, rows = {}, []
for line in gzip.open("lists/2099.01.01.testdb_drop.tsv.gz", "rt"):
    line = line.rstrip("\n")
    if line.startswith("# "): k, _, v = line[2:].partition("\t"); header[k] = v
    elif not line.startswith("type\t"): rows.append(line.split("\t"))
assert header["download_md5"] == md5("served/2099.01.01.testdb_drop.tar.gz"), "download md5"
files = {r[3]: r for r in rows if r[0] == "f"}
assert len(files) == 503, len(files)  # 500 + big.bin + the name with a space + the hard link
assert files["./testdb/big.bin"][2] == md5("src/a/testdb/big.bin")
assert files["./testdb/sub/deeper/with space.txt"][2] == md5("src/a/testdb/sub/deeper/with space.txt")
assert files["./testdb/hardlink"][2] == md5("src/a/testdb/sub/file_002.txt"), "hard link"
assert [r for r in rows if r[3] == "./testdb/link_to_file"][0][4] == "sub/file_001.txt", "symbolic link"
assert [r for r in rows if r[3].rstrip("/") == "./testdb/empty"][0][0] == "d", "empty folder"
norm = lambda name: name[2:].rstrip("/") if name.startswith("./") else name.rstrip("/")
listed = {norm(n) for n in subprocess.check_output(["tar", "-tzf", "served/2099.01.01.testdb_drop.tar.gz"]).decode().split("\n") if n}
assert listed == {norm(r[3]) for r in rows}, "the list has other names than tar -t"
print("files", len(files), "rows", len(rows))
PY

# Unpack as in docs/02-Installation.md
mkdir -p project/resources/databases/plain
(cd project/resources/databases && tar -xf ../../../served/2099.01.01.testdb_drop.tar.gz)
(cd project/resources && tar -xf ../../served/2099.01.01.otherdb.tar.gz)
cp served/2099_proteins.dmnd project/resources/databases/plain/
cd project
check="python3 $pipeline/check_resources.py --downloads ../downloads.tsv --lists ../lists"
expect "quick check of intact resources" 0 $check
expect "full check of intact resources" 0 $check --full
contains "all three are OK" "3 OK, 0 broken, 0 not installed"

# Break them
db=resources/databases/testdb
rm $db/sub/file_010.txt                                    # missing
truncate -s 100 $db/big.bin                                # cut off
python3 -c "
f = open('$db/sub/file_020.txt', 'r+b'); data = f.read(); f.seek(0); f.write(bytes([data[0] ^ 1]) + data[1:])"  # same size, other content
chmod 000 $db/sub/file_030.txt                             # unreadable
rm $db/link_to_file && ln -s sub/file_099.txt $db/link_to_file   # link points elsewhere
rmdir $db/empty                                            # empty folder missing
rm -r $db/sub/deeper                                       # folder with a file missing: 2 missing
echo extra > $db/sub/added_by_a_tool.txt                   # extra, no error
rm -r resources/otherdb                                    # a whole download missing
: > resources/databases/plain/2099_proteins.dmnd           # the plain file empty

expect "quick check finds the damage" 1 $check
for text in "1 link" "1 size" "1 unreadable" "4 missing" "NOT INSTALLED" "1 extra files"; do contains "quick: $text" "$text"; done
if grep -q "md5" resources_check/problems.tsv; then echo "FAIL  quick mode compared md5"; failures=$((failures + 1)); else echo "ok    quick mode doesn't read the files"; fi
expect "full check also finds the changed content" 1 $check --full
contains "full: the changed file" "1 md5"
grep -q "file_020.txt" resources_check/problems.tsv && echo "ok    problems.tsv names the changed file" || { echo "FAIL  problems.tsv"; failures=$((failures + 1)); }
mv ../lists/2099_proteins.dmnd.tsv.gz ../lists/away.gz
expect "a download without a list is skipped" 1 $check
contains "and named" "No checksum list yet, so not checked (build_checksums.py makes them): 2099_proteins.dmnd"
expect "only that one selected: exit code 2" 2 $check proteins.dmnd
mv ../lists/away.gz ../lists/2099_proteins.dmnd.tsv.gz
expect "only one download" 1 $check otherdb
contains "selection by name without date" "Checking 1 downloads"

# Repair with the printed commands; wget is a stand-in that reads from the test server
$check --full > out.txt 2>&1 || true
grep -E '^mkdir -p .* && cd .* && wget ' out.txt > repair.sh
echo "      repair commands:"; sed 's/^/        /' repair.sh
cat resources_check/2099.01.01.testdb_drop.repair.txt | sed 's/^/        list: /'
chmod 600 $db/sub/file_030.txt 2> /dev/null || true
PATH="/pipeline/tests/checksums:$PATH" bash -e repair.sh > repair.log 2>&1 || { echo "FAIL  repair commands"; cat repair.log; failures=$((failures + 1)); }
expect "full check after the repair" 0 $check --full
contains "all OK after the repair" "3 OK, 0 broken, 0 not installed"
contains "the extra file is still listed" "1 extra files"

echo
if [ "$failures" -eq 0 ]; then echo "All checks passed"; else echo "$failures checks FAILED"; exit 1; fi
