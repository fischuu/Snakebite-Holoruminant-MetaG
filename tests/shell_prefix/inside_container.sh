#!/usr/bin/env bash
# Runs in the container: the functions that every rule's command starts with, used as a rule uses them.
# /t/prefix.sh is the prefix, made by prefix.py from the Snakefile.
fail=0
check() { if [ "$2" = "$3" ]; then echo "ok: $1"; else echo "FAILED: $1: expected [$2], got [$3]"; fail=1; fi; }
mkdir -p /work/db_folder /work/fast /work/disk /work/out && cd /work
echo "one file" > /work/one.dmnd
echo a > db_folder/hash.k2d; echo b > db_folder/opts.k2d; echo c > db_folder/other.txt

run() { bash -c "$(cat /t/prefix.sh) $1" > /work/out/stdout 2> /work/out/stderr; echo $?; }

rc=$(run 'job_tmp work /work/fast/x.XXXXXX; echo "$work" > /work/out/place; touch "$work/file"; [ -d "$work" ]')
check "job_tmp makes a folder" 0 "$rc"
check "and it is gone after the job" 0 "$(ls /work/fast | wc -l | tr -d ' ')"
rc=$(run 'job_tmp work /work/fast/x.XXXXXX; job_tmp two /work/fast/y.XXXXXX; false')
check "a failing job ends with its error" 1 "$rc"
check "and both folders are gone" 0 "$(ls /work/fast | wc -l | tr -d ' ')"
rc=$(run 'job_tmp work /work/fast/x.XXXXXX; kill -TERM $$; sleep 5')
check "a job that gets TERM ends with 143" 143 "$rc"
check "and its folder is gone" 0 "$(ls /work/fast | wc -l | tr -d ' ')"
rc=$(run 'job_tmp work /nonexistent/x.XXXXXX; echo not reached')
check "job_tmp fails where no folder can be made" 1 "$rc"
check "and the command stops there" 0 "$(grep -c 'not reached' /work/out/stdout)"

rc=$(run 'stage_database db name /work/one.dmnd /work/fast /work/disk 1 1; echo "$db" > /work/out/db; cat "$db" > /work/out/content')
check "a file is staged" 0 "$rc"
check "into a folder of the job in the fast place" "/work/fast/name.XXXXXX/one.dmnd" "$(sed -E 's#\.[[:alnum:]]{6}/#.XXXXXX/#' /work/out/db)"
check "with its content" "one file" "$(cat /work/out/content)"
check "and the copy is gone afterwards" 0 "$(ls /work/fast | wc -l | tr -d ' ')"
rc=$(run 'stage_database db name /work/db_folder /work/fast /work/disk 1 1 "*.k2d"; echo "$db" > /work/out/db; ls "$db" | tr "\n" " " > /work/out/content')
check "a folder is staged" 0 "$rc"
check "with only the files asked for" "hash.k2d opts.k2d " "$(cat /work/out/content)"
check "and its place is the folder" "/work/fast/name.XXXXXX" "$(sed -E 's#\.[[:alnum:]]{6}$#.XXXXXX#' /work/out/db)"
rc=$(run 'stage_database db name /work/one.dmnd "" /work/disk 1 1; echo "$db" > /work/out/db')
check "without a fast place the local disk is taken" "/work/disk/name.XXXXXX/one.dmnd" "$(sed -E 's#\.[[:alnum:]]{6}/#.XXXXXX/#' /work/out/db)"
rc=$(run 'stage_database db name /work/one.dmnd /nonexistent /nonexistent2 1 2; echo "not reached"')
check "no room and not the last attempt: the job stops" 1 "$rc"
check "before the tool runs" 0 "$(grep -c 'not reached' /work/out/stdout)"
rc=$(run 'stage_database db name /work/one.dmnd /nonexistent /nonexistent2 2 2; echo "$db" > /work/out/db')
check "no room and the last attempt: the job goes on" 0 "$rc"
check "with the database where it is" "/work/one.dmnd" "$(cat /work/out/db)"
ln -s /work/one.dmnd /work/link.dmnd
rc=$(run 'stage_database db name /work/link.dmnd /work/fast /work/disk 1 1; [ ! -L "$db" ] && cat "$db" > /work/out/content')
check "a link to a database is copied as the file" 0 "$rc"

mkdir -p /work/logs
rc=$(run 'try_log=/work/logs/a.log.try1; exec > "$try_log" 2>&1; job_tmp work /work/fast/x.XXXXXX; echo "the tool says no"; false')
check "a failing job with a log per attempt fails" 1 "$rc"
check "its log has the reason" 1 "$(grep -c 'the tool says no' /work/logs/a.log)"
check "and a last line that says it failed" 1 "$(grep -c '^FAILED with exit code 1' /work/logs/a.log)"
check "the job's own output shows the end of the log" 1 "$(grep -c 'the tool says no' /work/out/stderr)"
check "and the folder is gone" 0 "$(ls /work/fast | wc -l | tr -d ' ')"

# A rule with something of its own to do at its end defines before_exit, which gets the status the command ended with
rc=$(run 'try_log=/work/logs/b.log.try1; exec > "$try_log" 2>&1; before_exit() { echo "own clean-up after status $1"; false; }; job_tmp work /work/fast/x.XXXXXX; echo "the tool says no"; (exit 7)')
check "a failing job with its own clean-up keeps its exit code" 7 "$rc"
check "its clean-up ran" 1 "$(grep -c 'own clean-up after status 7' /work/logs/b.log)"
check "the log says what the job ended with" 1 "$(grep -c '^FAILED with exit code 7' /work/logs/b.log)"
check "and the folder is gone, also when the clean-up itself fails" 0 "$(ls /work/fast | wc -l | tr -d ' ')"
rc=$(run 'try_log=/work/logs/c.log.try1; exec > "$try_log" 2>&1; before_exit() { echo "own clean-up after status $1"; }; echo fine; mv "$try_log" /work/logs/c.log')
check "a job that works ends with 0" 0 "$rc"
check "its clean-up ran too" 1 "$(grep -c 'own clean-up after status 0' /work/logs/c.log)"
check "and its log has no line about a failure" 0 "$(grep -c FAILED /work/logs/c.log)"
# Rules from before job_tmp set their own trap, and start it with report_failed_attempt
rc=$(run 'try_log=/work/logs/d.log.try1; exec > "$try_log" 2>&1; trap "report_failed_attempt; echo old trap >> /work/logs/d.trap" EXIT; echo "the tool says no"; (exit 3)')
check "a rule with a trap of its own keeps its exit code" 3 "$rc"
check "and still gets the log of the failed attempt" 1 "$(grep -c '^FAILED with exit code 3' /work/logs/d.log)"
if [ "$fail" -ne 0 ]; then echo "Some checks failed"; exit 1; fi
echo "All checks passed"
