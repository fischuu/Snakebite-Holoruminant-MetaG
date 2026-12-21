# A rule that fails on purpose, to try out on a cluster what happens after an error: its first attempt fails after
# 20 seconds, and the next one, with the next resource set, finishes. It writes done.txt and log_file.txt into the
# project folder. It only exists with `test_error: "True"` in config.yaml, so that users and Snakekeeper don't see it.
# Without a line in escalation.yaml it gets small, medium, large, so it is tried again.
if str(config.get("test_error", "False")).strip().lower() in ("true", "yes", "on", "1"):

    rule test_error:
        output:
            "done.txt",
        params:
            fail_at_sec=20,  # Set to the second at which to simulate failure, or None
        threads: esc("cpus", "test_error")
        resources:
            runtime=esc("runtime", "test_error"),
            mem_mb=esc("mem_mb", "test_error"),
            cpus_per_task=esc("cpus", "test_error"),
            slurm_partition=esc("partition", "test_error"),
            gres=lambda wc, attempt: f"{get_resources(wc, attempt, 'test_error')['nvme']}",
            attempt=esc("attempt", "test_error"),
        log:
            "log_file.txt",
        shell:
            """
            try_log={log}.try{resources.attempt}
            echo "Starting dummy 1-minute loop..." > "$try_log"
            debug "attempt={resources.attempt} fail_at_sec={params.fail_at_sec}" 2>> "$try_log"
            for sec in {{10..60..10}}; do
                echo "Elapsed: $sec seconds" >> "$try_log"
                if [ "{params.fail_at_sec}" = "$sec" ]; then
                    if [ {resources.attempt} = 1 ]; then
                      echo "Simulated error at $sec seconds on attempt {resources.attempt}!" >> "$try_log"
                      ls --someUnknownFlag
                    fi
                fi
                sleep 10
            done
            echo "Done waiting!" > {output}
            """
