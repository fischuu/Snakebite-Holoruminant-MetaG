#!/usr/bin/env bash
# Runs in the mini cluster: the real Snakefile and rules on real SLURM, with the stand-in for bgzip of tests/escalation
set -uo pipefail
export PATH=/opt/snakemake/bin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin PYTHONDONTWRITEBYTECODE=1
project=/scratch/project_demo/checksums_test
targets="results/reference/hosts/one.fa.gz results/reference/hosts/two.fa.gz results/reads/s1.L1_1.fq.gz"
failures=0
check() {  # <description> <expected> <actual>
    if [ "$2" = "$3" ]; then echo "ok: $1"; else echo "FAILED: $1: expected [$2], got [$3]"; failures=$((failures + 1)); fi
}
run_pipeline() {
    PATH=/pipeline/tests/escalation/stubs:$PATH snakemake -s /pipeline/workflow/Snakefile \
        --configfile config/config.yaml --profile config/profiles/mini \
        --restart-times 0 --retries 0 --slurm-keep-successful-logs $targets "$@" > run.log 2>&1
}

rm -rf "$project"
mkdir -p "$project/resources" "$project/config/profiles/mini"
cd "$project" || exit 1
cp -r /pipeline/config/. config/
for host in one two; do printf '>%s\nACGT\n' "$host" | gzip > resources/$host.fa.gz; done
echo read | gzip | tee r1.gz > r2.gz
printf 'sample_id\tlibrary_id\tforward_filename\treverse_filename\tforward_adapter\treverse_adapter\tassembly_ids\ns1\tL1\tr1.gz\tr2.gz\tA\tC\ta1\n' > config/samples.tsv
python - <<PY
import yaml
c = yaml.safe_load(open("config/config.yaml"))
c["pipeline_folder"] = "/pipeline/"
c["resource_sets"] = {name: {"runtime": 5, "mem_mb": 500, "cpus": 1, "partition": "small", "nvme": ""} for name in c["resource_sets"]}
c["result_checksums"] = "False"
yaml.safe_dump(c, open("config/config.yaml", "w"))
f = yaml.safe_load(open("config/features.yaml"))
f["hosts"] = {"one": "resources/one.fa.gz", "two": "resources/two.fa.gz"}
yaml.safe_dump(f, open("config/features.yaml", "w"))
PY
cat > config/profiles/mini/config.yaml <<PROFILE
executor: slurm
jobs: 5
latency-wait: 5
default-resources:
    slurm_account: "project_demo"
    slurm_partition: "small"
    runtime: 5
    mem_mb: 200
    cpus_per_task: 1
PROFILE

echo "== The pipeline on SLURM, Snakemake $(snakemake --version)"
run_pipeline
check "switched off, the run makes no lists" "0 0" "$? $(find results -name '*.md5' | wc -l)"
sed -i '/^result_checksums/d' config/config.yaml
run_pipeline
check "an older config.yaml has them on, and nothing runs again" "0 1" "$? $(grep -c 'Nothing to be done' run.log)"
run_pipeline --forceall
check "the run succeeds" 0 $?
check "the jobs ran on SLURM" 3 "$(grep -c 'has been submitted with SLURM jobid' run.log)"
check "the list has the results of both jobs" "hosts/one.fa.gz hosts/two.fa.gz" "$(awk '{print $2}' results/reference/hosts.md5 | paste -sd ' ' -)"
(cd results/reference && md5sum -c --quiet hosts.md5) > md5sum.txt 2>&1
check "md5sum accepts it" "0 0" "$? $(wc -l < md5sum.txt)"
check "the links to the raw reads aren't listed" 0 "$(find results -name 'reads.md5' | wc -l)"
check "the end of the run says where the lists are" 1 "$(grep -c 'Checksums of the new results are in 1 lists' run.log)"
check "nothing is left of the single jobs" 0 "$(find results/.checksums -type f | wc -l)"
run_pipeline
check "the next run has nothing to do" 1 "$(grep -c 'Nothing to be done' run.log)"
sbatch -W -A project_demo -p small -t 5 -o end_time.txt --wrap 'echo "${SLURM_JOB_END_TIME:-}"' > /dev/null
check "SLURM tells a job when its time ends, which the script uses" 1 "$(grep -cE '^[0-9]{10}$' end_time.txt)"

echo "== One job fails, the other one makes a new result"
truncate -s 0 resources/one.fa.gz
printf '>two\nACGTACGT\n' | gzip > resources/two.fa.gz
run_pipeline --keep-going
check "the run fails" 1 $?
python /pipeline/workflow/scripts/result_checksums.py check > out.txt 2>&1
check "check finds that the result of the failed job is gone" "1 1" "$? $(grep -c 'MISSING  results/reference/hosts/one.fa.gz' out.txt)"
check "the new result is correct, so the list was also updated after a failed run" 0 "$(grep -c 'two.fa.gz' out.txt)"

if [ "$failures" -gt 0 ]; then echo "$failures check(s) failed"; tail -30 run.log; exit 1; fi
echo "All checks passed"
