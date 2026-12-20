# The functions that the reports of the Snakebite pipelines share. This file is the same in all pipelines whose report_helpers.R comes
# from Snakebite-Holoruminant-MetaG. A function that a pipeline left out is skipped, one that it added has a test in test_report_own.R.

has <- function(name) exists(name, mode = "function")

SETS <- c("resource_sets:",
          "  small: {runtime: 30, mem_mb: 8000, cpus: 2, partition: small, nvme: ''}",
          "  medium: {runtime: 120, mem_mb: 32000, cpus: 8, partition: small, nvme: ''}",
          "  large: {runtime: 600, mem_mb: 100000, cpus: 16, partition: large, nvme: 'nvme:500'}")

# A project with two libraries, as render_report.R finds it
start <- function(module = "reads") {
  write("config/config.yaml", c(SETS, "assembler: megahit", "params-file: config/p.yaml"))
  write("config/p.yaml", c("reads:", "  fastqc:", "    kmers: 7"))
  write("config/.docker.yml", c("fastqc: docker://x/fastqc:1", "old: docker://x/old:1"))
  write("config/features.yaml", "hosts: {}")
  write("config/escalation.yaml", c("reads__link: medium, large", "reads__big: large"))
  write("config/samples.tsv", c("sample_id\tlibrary_id\tforward_filename\tassembly_ids", "cow\tL1\ta\ta1, a2", "cow\tL2\tb\ta1"))
  write("workflow/scripts/R/report_tools.tsv", folder = pipeline_folder, c(
    "module\ttool\timage_key\tversion_name\tpurpose\tcitation", "all\tSnakemake\t\tsnakemake\tWorkflow\tM\u00f6lder", "reads\tFastQC\tfastqc\tfastqc\tQuality\tAndrews",
    "reads\tOldTool\told\told\tOld\t", "other\tBWA\tbwa\tbwa\tMapping\tLi"))
  write("workflow/scripts/R/tool_versions.tsv", c("key\timage\ttool\tversion", "fastqc\tx/fastqc:1\tfastqc\t0.12.1"), folder = pipeline_folder)
  report_start(module)
}

benchmark <- function(name, seconds, memory, cpu) {
  write(name, c("s\th:m:s\tmax_rss\tio_in\tio_out\tcpu_time", paste(seconds, "0:00:00", memory, 1, 2, cpu, sep = "\t")))
}

# Two jobs of one rule, one of them with a log, and a rule that almost reached its limit
jobs <- function() {
  start()
  set(rule_table = "reads__link|results/reads/link/benchmark/{sample}.tsv|0;reads__big|results/reads/big/benchmark.tsv|0;helpers__x|{prefix}.x.tsv|1")
  benchmark("results/reads/link/benchmark/a.tsv", 600, 1000, 900)
  benchmark("results/reads/link/benchmark/b.tsv", 300, 2000, 300)
  benchmark("results/reads/big/benchmark.tsv", 3600, 99000, 36000)
  benchmark("results/reads/link/index.x.tsv", 10, "-", "-")
  write(".snakemake/log/2026-01-01T000000.1.snakemake.log", c(
    "rule reads__link:", "    jobid: 3", "    benchmark: results/reads/link/benchmark/a.tsv", "    wildcards: sample=a", "    threads: 16",
    "    resources: tmpdir=<TBD>, mem_mb=100000, runtime=600, slurm_partition=large, attempt=2", "Finished jobid: 3 (Rule: reads__link)", "",
    "localrule all:", "    jobid: 0", "Error in rule reads__big:"))
}

# ---- Text -------------------------------------------------------------------------------------------

test("numbers as text", {
  equal(fmt_int(c(1234567, NA, 2.6)), c("1,234,567", "-", "3"))
  equal(fmt_num(c(1234.56, NA)), c("1,234.6", "-"))
  equal(fmt_num(1.234, 2), "1.23")
  equal(fmt_pct(c(12.345, NA)), c("12.3%", "-"))
  equal(fmt_bytes(c(NA, 0, 1023, 1024, 1.5 * 1024^3)), c("-", "0 B", "1023 B", "1.0 KiB", "1.5 GiB"))
  equal(fmt_bp(c(NA, 999, 1500, 2.5e6, 3.1e9)), c("-", "999 bp", "1.5 kb", "2.50 Mb", "3.10 Gb"))
  equal(fmt_duration(c(NA, 59.6, 3661, 360000)), c("-", "0:01:00", "1:01:01", "100:00:00"))
  equal(c(plural(1, "job"), plural(2000, "job"), plural(2, "library", "libraries")), c("1 job", "2,000 jobs", "2 libraries"))
})

test("a value if there is none", {
  equal(list(NULL %||% 1, character(0) %||% 1, 2 %||% 1), list(1, 1, 2))
})

test("paths in the project", {
  equal(p("a", "b"), file.path(project_folder, "a", "b"))
  equal(rel(c(p("a", "b"), "/elsewhere/b")), c("a/b", "/elsewhere/b"))
})

test("text that LaTeX can print", {
  equal(safe_text("M\u00f6lder \u2192 x"), "M\u00f6lder ? x")
  equal(latex_escape("50% of a_b & {c} #1 $2 ~ ^"), "50\\% of a\\_b \\& \\{c\\} \\#1 \\$2 \\textasciitilde{} \\textasciicircum{}")
})

test("paragraphs, lists and headings", {
  contains(printed(para("one ", "two \u2192")), "one two ?")
  contains(printed(bullets(c("a", "b"))), "- a\n- b")
  equal(printed(bullets(character(0))), "")
  contains(printed(heading("Title", 2)), "\n## Title\n")
})

test("an error costs one section and not the report", {
  contains(printed(section("Good", para("hello"))), "# Good", "hello")
  contains(printed(section("Bad", stop("no `x`"))), "# Bad", "could not be produced", "no  x ")
  equal(ctx$errors, "Bad: no  x ")
})

test("a tool whose output can't be read", {
  equal(load_tool("good", 5), 5)
  equal(load_tool("bad", stop("strange file"), "nothing"), "nothing")
  contains(printed(no_output("bad", "results/bad")), "The output of bad in `results/bad` could not be read", "strange file")
  contains(printed(no_output("other", "results/other")), "No output of other was found in `results/other`", "not finished")
})

# ---- Tables and figures -----------------------------------------------------------------------------

test("numbers are aligned right", {
  equal(guess_align(data.frame(a = 1, b = "x", c = "12 GiB", d = "-", e = "3.5%")), "rlrlr")
})

test("a table, and the file with all its rows", {
  start()
  text <- printed(show_table(data.frame(name = c(strrep("x", 90), "b", "c"), n = 1:3), "50% of_all", "t", max_rows = 2, note = "A note."))
  contains(text, "\\captionof{table}{50\\% of\\_all}", paste0(strrep("x", 67), "..."), "first 2 of 3 rows", "tables/t.tsv", "A note.")
  equal(nrow(read_table_quiet(p("Rreports/reads/tables/t.tsv"))), 3)
  show_table(data.frame(n = "1.0"), "x", "raw", export = data.frame(n = 1.04))
  equal(read_table_quiet(p("Rreports/reads/tables/raw.tsv"))$n, 1.04)
  contains(printed(show_table(data.frame(n = 1:30), "x", "long")), "\\begin{longtable}")
  contains(printed(show_table(data.frame(a = strrep("x", 60), b = strrep("y", 60)), "x", "wide")), "\\resizebox")
})

test("a figure as two files", {
  start()
  contains(printed(show_figure(ggplot(data.frame(x = 1), aes(x, x)) + geom_point() + theme_report(), "f", "A_b", width = 3.4, height = 2)),
           "\\includegraphics[width=0.5\\linewidth]", "\\captionof{figure}{A\\_b}")
  equal(file.exists(p("Rreports/reads/figures", c("f.pdf", "f.png"))), c(TRUE, TRUE))
})

test("the look of the figures", {
  equal(theme_report()$legend.position, "bottom")
  equal(c(rows_height(1), rows_height(100)), c(2.2, 18.3))
  equal(inherits(library_axis(61)$axis.text.y, "element_blank"), TRUE)
  equal(is.null(library_axis(60)$axis.text.y), TRUE)
  equal(top_n_other(c("a", "b", "c", "a"), c(5, 1, 3, 5), n = 2), c("a", "Other", "c", "a"))
  colours <- category_colours(c("x", "Other", "y"))
  equal(list(names(colours), unname(colours)), list(c("x", "Other", "y"), c("#0072B2", "#999999", "#009E73")))
})

# ---- Formats ----------------------------------------------------------------------------------------

test("tables and YAML", {
  equal(read_table_quiet(write("t.tsv", c("a\tb", "1\tx")))$b, "x")
  equal(read_yaml_if_there(write("a.yaml", "a: 1")), list(a = 1))
  equal(read_yaml_if_there(p("nowhere.yaml")), list())
})

if (has("read_emapper")) test("eggNOG-mapper", {
  row <- paste(c("gene1", rep("x", 19), "PF1"), collapse = "\t")
  found <- read_emapper(write("e1", c("## comment", row)))
  equal(list(found$query, found$PFAMs, ncol(found)), list("gene1", "PF1", 21L))
  equal(names(read_emapper(write("e2", c("#query\tscore", "g\t5")))), c("query", "score"))
  equal(is.null(read_emapper(write("e3", "# nothing"))), TRUE)
})

if (has("read_flagstat")) test("samtools", {
  found <- read_flagstat(write("f", c("110 + 0 in total (QC-passed reads + QC-failed reads)", "100 + 0 primary", "90 + 0 mapped (81.82% : N/A)", "80 + 0 primary mapped (80.00% : N/A)",
                                      "70 + 0 properly paired (70.00% : N/A)")))
  equal(unlist(found), c(110, 100, 90, 80, 70))
  stats <- read_samstats(write("s", c("# x", "SN\traw total sequences:\t100\t# more", "SN\terror rate:\t1.5e-03\t# x", "IS\t1\t2")))
  equal(list(names(stats), unname(stats)), list(c("raw total sequences", "error rate"), c(100, 0.0015)))
})

if (has("fasta_table")) test("contigs", {
  con <- gzfile(p("a.fa.gz"), "w")
  writeLines(c(">c1 x", "ACGT", "GG", ">c2", "AT"), con)
  close(con)
  found <- fasta_table(p("a.fa.gz"))
  equal(list(found$contig, found$length, found$gc), list(c("c1", "c2"), c(6, 2), c(4, 0)))
  stats <- length_stats(c(10000, 20000, 30000, 40000))
  equal(unlist(stats[c("contigs", "total_bp", "longest", "N50", "L50", "N90", "contigs_ge_5kb", "contigs_ge_50kb")]), c(4, 1e5, 40000, 30000, 2, 20000, 4, 0))
  equal(is.na(length_stats(numeric(0))$N50), TRUE)
})

FASTQC <- c("##FastQC\t0.12.1", ">>Basic Statistics\tpass", "#Measure\tValue", "Encoding\tSanger", "Total Sequences\t4", "Sequence length\t10-20", "%GC\t40", ">>END_MODULE",
            ">>Per base sequence quality\twarn", "#Base\tMean", "1\t38", ">>END_MODULE", ">>Per sequence quality scores\tpass", "#Quality\tCount", "20\t1", "36\t3", ">>END_MODULE",
            ">>Sequence Length Distribution\tpass", "#Length\tCount", "10-11\t2", "20\t2", ">>END_MODULE", ">>Sequence Duplication Levels\tfail", "#Total Deduplicated Percentage\t87.5",
            "#Duplication Level\tPercentage of total", "1\t100", ">>END_MODULE", ">>Overrepresented sequences\tpass", ">>END_MODULE",
            ">>Adapter Content\tpass", "#Position\tIllumina\tPolyA", "1\t0\t2.5", ">>END_MODULE")

if (has("read_fastqc")) test("FastQC", {
  qc <- read_fastqc(zip_of("a_fastqc.zip", "a_fastqc/fastqc_data.txt", FASTQC))
  equal(list(qc$basic[["%GC"]], qc$per_base$Mean, qc$deduplicated_pct, is.null(qc$overrepresented)), list("40", "38", 87.5, TRUE))
  equal(qc$status$status[qc$status$module == "Sequence Duplication Levels"], "fail")
  summary <- fastqc_summary(qc)
  equal(unlist(summary[c("reads", "bases", "gc_pct", "mean_quality", "reads_q30_pct", "deduplicated_pct", "max_adapter_pct")]), c(4, 61, 40, 32, 75, 87.5, 2.5))
  plot <- fastqc_status_plot(dplyr::mutate(qc$status, file = "a"))
  equal(nrow(ggplot_build(plot)$data[[1]]), nrow(qc$status))
  contains(printed(fastqc_notes()), "*Per sequence GC content*", "*Adapter Content*")
})

# ---- The project ------------------------------------------------------------------------------------

test("what a report knows about the project", {
  start()
  equal(list(ctx$module, ctx$config$assembler, ctx$docker$fastqc), list("reads", "megahit", "docker://x/fastqc:1"))
  equal(dir.exists(p("Rreports/reads", c("tables", "figures"))), c(TRUE, TRUE))
  equal(libraries(), c("cow.L1", "cow.L2"))
  equal(config_value("reads", "fastqc", "kmers"), 7)
})

if (has("assembly_members")) test("assemblies", {
  start()
  equal(as.data.frame(assembly_members()), data.frame(library = c("cow.L1", "cow.L1", "cow.L2"), assembly_id = c("a1", "a2", "a1")))
  equal(assembly_fasta("a1"), p("results/assemble/megahit/a1.fa.gz"))
  write("results/assemble/metaspades/a1.fa.gz", "")
  equal(assembly_fasta("a1"), p("results/assemble/metaspades/a1.fa.gz"))
})

test("the files of a module", {
  start()
  equal(nrow(module_files()), 0)
  contains(printed(data_section(c(fastqc = "x"))), "Nothing has been written")
  write("results/reads/fastqc/a.html", strrep("x", 2047))
  write("results/reads/fastqc/a.log", "x")
  write("results/reads/benchmark/a.tsv", "x")
  write("results/reads/list.txt", "x")
  file.symlink(p("results/reads/list.txt"), p("results/reads/fastqc/link.txt"))
  files <- module_files()
  files <- files[order(files$relative), ]
  equal(files$tool, c("benchmark", "fastqc", "fastqc", "fastqc", "(this folder)"))
  equal(files$kind, c("Benchmarks", "Results", "Logs", "Results", "Results"))
  equal(sum(files$link), 1L)
  contains(printed(data_section(c(fastqc = "Reports of FastQC"))), "**2.0 KiB** in 4 files", "Another 1 files are only links", "Reports of FastQC", ".html")
  folders <- read_table_quiet(p("Rreports/reads/tables/data_per_folder.tsv"))
  equal(list(folders$folder[[1]], folders$bytes[[1]], folders$logs_bytes[[1]]), list("results/reads/fastqc/", 2050, 2))
  equal(nrow(read_table_quiet(p("Rreports/reads/tables/all_files.tsv"))), 4)
})

test("tools and their versions", {
  start()
  tools <- tools_table()
  equal(list(tools$tool, tools$version), list(c("Snakemake", "FastQC", "OldTool"), c("9.1.0", "0.12.1", "see the image")))
  equal(c(tv("FastQC"), tv("OldTool"), tv("unknown")), c("FastQC (version 0.12.1)", "OldTool", "unknown"))
  contains(printed(tools_section()), "x/fastqc:1", "## References", "- Andrews")
  contains(printed(about_section()), "version 0.0.1", R.version.string, project_folder)
})

# ---- Resources --------------------------------------------------------------------------------------

test("rules and resource sets", {
  start()
  equal(nrow(module_rule_table()), 0)
  set(rule_table = "a|x/{s}.tsv|1;b|y.tsv|0")
  equal(as.list(module_rule_table()), list(c("a", "b"), c("x/{s}.tsv", "y.tsv"), c(TRUE, FALSE)))
  sets <- read_resource_sets()
  equal(list(sets$tier, sets$mem_mb, sets$nvme_gb), list(c("small", "medium", "large"), c(8000, 32000, 100000), c(0, 0, 500)))
  equal(read_escalation()$reads__link, c("medium", "large"))
  equal(escalation_order("reads__big", read_escalation()), "large")
  equal(escalation_order("not_listed", read_escalation()), c("small", "medium", "large"))
})

test("Snakemake's logs", {
  jobs()
  found <- read_snakemake_logs()
  link <- found$jobs[found$jobs$rule == "reads__link", ]
  equal(list(link$benchmark, link$threads, link$mem_mb, link$runtime_min, link$partition, link$attempt, link$finished),
        list("results/reads/link/benchmark/a.tsv", 16, 100000, 600, "large", 2, TRUE))
  equal(list(found$failures$rule, nrow(found$jobs)), list("reads__big", 2L))
})

test("requested and used resources of each job", {
  jobs()
  found <- collect_jobs()
  found <- found[order(-found$wall_s), ]
  equal(found$rule, c("reads__big", "reads__link", "reads__link", "helpers__x"))
  equal(list(found$source, found$tier, found$mem_mb, found$threads), list(c("configuration", "log", "configuration", "configuration"), c("large", "large", "medium", "small"),
                                                                         c(100000, 100000, 32000, 8000), c(16, 16, 8, 2)))
  rules <- summarise_rules(found)
  link <- rules[rules$rule == "reads__link", ]
  equal(unlist(link[c("jobs", "retried_jobs", "req_mem_mb", "peak_mb", "mean_peak_mb", "cores_peak", "cores_mean", "wall_total_s")]), c(2, 1, 100000, 2000, 1500, 1.5, 4 / 3, 900))
  equal(c(link$mem_used_pct, link$time_used_pct), c(100 * 2000 / 32000, 100 * 300 / 7200))
  equal(link$core_hours_reserved, (600 * 16 + 300 * 8) / 3600)
})

test("a helper rule that runs in the folder of a module", {
  start()
  set(rule_table = "helpers__x|{prefix}.x.tsv|0;helpers__y|benchmark/{prefix}.y.tsv|0")
  log <- character(0)
  for (file in c("results/reads/link/a.x.tsv", "benchmark/results/reads/link/a.y.tsv")) {
    benchmark(file, 10, 100, 10)
    log <- c(log, "rule helpers__z:", "    jobid: 3", paste("    benchmark:", file), "    threads: 16", "    resources: mem_mb=100000, runtime=600, attempt=3")
  }
  benchmark("results/other/link/b.x.tsv", 10, 100, 10)  # of another module
  write(".snakemake/log/2026-01-01T000000.1.snakemake.log", log)
  found <- collect_jobs()
  equal(list(found$rule, found$benchmark), list(c("helpers__y", "helpers__x"), c("benchmark/results/reads/link/a.y.tsv", "results/reads/link/a.x.tsv")))
  equal(list(found$source, found$attempt), list(c("log", "log"), c(3, 3)))
})

# One rule on the set medium that used little. Each test changes what matters to it
measured <- function(...) {
  row <- list(rule = "r", jobs = 2, uses_shm = FALSE, first_tier = "medium", final_tier = "medium", retried_jobs = 0, req_cpus = 8, wall_max_s = 600, peak_mb = 1000, cores_peak = 1.5,
              mem_used_pct = 3, time_used_pct = 8, core_hours_reserved = 1, gb_hours_reserved = 1)
  suggest_rule(as_tibble(modifyList(row, list(...))), read_resource_sets(), c("medium", "large"))
}

test("suggestions for a rule", {
  start()
  advice <- function(...) unlist(measured(...)[c("action", "tier")])
  equal(advice(), c("reduce", "small"))
  equal(advice(first_tier = "small", final_tier = "small"), c("keep", "small"))
  equal(advice(first_tier = "small", retried_jobs = 1), c("start higher", "medium"))
  equal(advice(first_tier = "gone"), c("check", "gone"))
  equal(advice(uses_shm = TRUE), c("keep", "medium"))  # the benchmark doesn't see a database in /dev/shm
  equal(advice(peak_mb = NA_real_), c("not measured", "medium"))
  equal(advice(peak_mb = NA_real_, time_used_pct = 95, wall_max_s = 6900), c("raise", "large"))
  equal(advice(peak_mb = 30000, mem_used_pct = 94), c("raise", "large"))
  equal(advice(first_tier = "large", final_tier = "large"), c("keep", "large"))  # it keeps its local disk
})

test("suggestions for a set that doesn't exist", {
  start()
  full <- measured(first_tier = "large", final_tier = "large", peak_mb = 99000, mem_used_pct = 99)
  equal(full$tier, "large")
  contains(full$custom, "Add a set with at least 129 GB")
  contains(measured(peak_mb = 20000, core_hours_reserved = 10)$custom, "A set of about 26 GB, 2 CPUs and 1 h would fit better")
  equal(measured(peak_mb = 20000)$custom, "")
})

test("the new line for escalation.yaml", {
  start()
  sets <- read_resource_sets()
  equal(new_chain("medium", c("small", "medium", "large"), sets), c("medium", "large"))
  equal(new_chain("small", c("medium", "gone"), sets), c("small", "medium"))
})

test("the section on resources", {
  start()
  contains(printed(resource_section()), "No benchmark files")
  jobs()
  rules <- add_suggestions(summarise_rules(collect_jobs()))
  equal(rules$action[match(c("reads__link", "reads__big"), rules$rule)], c("start higher", "raise"))
  equal(rules$new_chain[match("reads__link", rules$rule)], "large")
  contains(printed(resource_section()), "**4 jobs** of 3 rules", "1 job needed more than one attempt", "reads__link: large")
  contains(readLines(p("Rreports/reads/escalation_suggestions.yaml")), "reads__link: large  # was: medium, large")
})

test("the end of a report", {
  start()
  contains(printed(report_end()), "# How much data this module wrote", "# Resources: requested", "# Tools, versions", "# About this report")
  equal(length(readLines(p("Rreports/reads/section_errors.txt"))), 0)
})
