# Test the functions of the reports, workflow/scripts/R/report_helpers.R. This file is the same in all Snakebite pipelines.
#
#   Rscript tests/functions/run.R            run the tests, and name the functions that no test calls
#   Rscript tests/functions/run.R --prove    also check that the tests notice a function that does nothing
#
# It does for R what run.py does for Python, see there. Every test has its own copy of the functions and an empty project, so
# tests can change `ctx` and write files. In a test there are
#
#   equal(found, expected)                     the same values
#   contains(text, "a", "b")                   each of these is in the text
#   stops(code, "message")                     the code stops with this message
#   printed(code)                              what the code prints, as one text
#   write("config/config.yaml", lines)         a file in the project
#   zip_of("a.zip", "a/data.txt", lines)      a zip file in the project with one file in it
#   set(rule_table = "...")                    a variable that render_report.R would give to the report
#
# A test for a bug nobody has fixed yet gets known_bug = "what is wrong". It is named in every run, and once the bug is fixed the run
# fails until that is taken away. Needs the packages of the report: an R with them, or the image `report` of config/.docker.yml.

args <- commandArgs(trailingOnly = FALSE)
here <- dirname(normalizePath(sub("^--file=", "", grep("^--file=", args, value = TRUE)[[1]])))
root <- normalizePath(file.path(here, "..", ".."))
prove <- "--prove" %in% args
SOURCE <- "workflow/scripts/R/report_helpers.R"
code <- parse(file.path(root, SOURCE), keep.source = FALSE)
files <- list.files(here, "^test_.*\\.R$", full.names = TRUE)

# ---- What a test can use --------------------------------------------------------------------------

tools <- new.env(parent = globalenv())
with(tools, {
  equal <- function(found, expected) {
    same <- all.equal(found, expected, check.attributes = FALSE)
    if (!isTRUE(same)) {
      stop("expected ", paste(deparse(expected), collapse = " "), ", found ", paste(deparse(found), collapse = " "), call. = FALSE)
    }
  }
  contains <- function(text, ...) {
    if (length(text) == 0) stop("no text", call. = FALSE)
    for (piece in c(...)) {
      if (!any(grepl(piece, text, fixed = TRUE))) stop("'", piece, "' isn't in: ", paste(text, collapse = "\n"), call. = FALSE)
    }
  }
  stops <- function(code, message) {
    said <- tryCatch({ force(code); NULL }, error = conditionMessage)
    if (is.null(said)) stop("this should stop with: ", message, call. = FALSE)
    contains(said, message)
  }
  printed <- function(code) paste(utils::capture.output(code), collapse = "\n")
})

# A fresh copy of the functions. The calls go into `seen`, and the function `broken` does nothing
copy_of <- function(broken = NULL, seen = NULL) {
  space <- new.env(parent = tools)
  base <- tempfile("project_")
  dir.create(file.path(base, "pipeline"), recursive = TRUE)
  dir.create(file.path(base, "project"))
  base <- normalizePath(base)
  space$project_folder <- file.path(base, "project")
  space$pipeline_folder <- file.path(base, "pipeline")
  space$features_file <- "config/features.yaml"
  space$sample_file <- "config/samples.tsv"
  space$rule_table <- ""
  space$pipeline_version <- "0.0.1"
  space$snakemake_version <- "9.1.0"
  for (expression in code) eval(expression, space)
  for (name in functions_of(space)) {
    f <- get(name, space)
    if (!is.null(broken) && name == broken) body(f) <- quote(NULL)
    if (!is.null(seen)) body(f) <- bquote({ .(function(n) assign(n, TRUE, seen))(.(name)); .(body(f)) })
    assign(name, f, space)
  }
  space$set <- function(...) list2env(list(...), space)
  space$write <- function(name, lines, folder = space$project_folder) {
    path <- file.path(folder, name)
    dir.create(dirname(path), recursive = TRUE, showWarnings = FALSE)
    writeLines(lines, path)
    invisible(path)
  }
  # A zip file in the project with one member, made from a gzip file, as not every container has the program zip
  space$zip_of <- function(file, member, lines) {
    path <- file.path(space$project_folder, file)
    con <- gzfile(path, "wb")
    writeBin(charToRaw(paste0(paste(lines, collapse = "\n"), "\n")), con)
    close(con)
    gz <- readBin(path, "raw", file.size(path))
    n <- length(gz)
    bytes <- function(x, size) writeBin(as.integer(x), raw(), size = size, endian = "little")
    data <- gz[11:(n - 8)]
    common <- c(bytes(c(0, 8, 0, 0), 2), gz[(n - 7):(n - 4)], bytes(length(data), 4), gz[(n - 3):n], bytes(c(nchar(member), 0), 2))
    start <- c(as.raw(c(0x50, 0x4b, 3, 4)), bytes(20, 2), common, charToRaw(member), data)
    index <- c(as.raw(c(0x50, 0x4b, 1, 2)), bytes(c(20, 20), 2), common, bytes(c(0, 0, 0), 2), bytes(c(0, 0), 4), charToRaw(member))
    end <- c(as.raw(c(0x50, 0x4b, 5, 6)), bytes(c(0, 0, 1, 1), 2), bytes(c(length(index), length(start)), 4), bytes(0, 2))
    writeBin(c(start, index, end), path)
    path
  }
  list(space = space, folder = base)
}

functions_of <- function(space) {
  names <- ls(space, all.names = TRUE)
  setdiff(names[vapply(names, function(name) is.function(get(name, space)), NA)], c("set", "write", "zip_of"))
}

# ---- The tests ------------------------------------------------------------------------------------

# A test file has calls of test() and, if they need it, functions and values that all of them share. A test after if () is left
# out where the condition isn't true
tests <- list()
calls <- function(x, name) is.call(x) && identical(x[[1]], as.name(name))
for (file in files) {
  expressions <- parse(file, keep.source = FALSE)
  is_test <- vapply(expressions, function(x) calls(x, "test") || calls(x, "if") && calls(x[[3]], "test"), NA)
  for (x in as.list(expressions[is_test])) {
    call <- match.call(function(name, code, known_bug = NULL) NULL, if (calls(x, "if")) x[[3]] else x)
    tests[[length(tests) + 1]] <- list(name = call$name, code = call$code, known_bug = call$known_bug, when = if (calls(x, "if")) x[[2]] else TRUE,
                                       shared = expressions[!is_test], file = basename(file))
  }
}

# NULL if the test passes, otherwise what went wrong
problem_of <- function(test, ...) {
  copy <- copy_of(...)
  on.exit(unlink(copy$folder, recursive = TRUE))
  space <- new.env(parent = copy$space)
  said <- NULL
  utils::capture.output(tryCatch(
    suppressWarnings(suppressMessages({
      for (x in test$shared) eval(x, space)
      eval(test$code, new.env(parent = space))
    })),
    error = function(e) said <<- conditionMessage(e)
  ))
  said
}

all_functions <- local({
  copy <- copy_of()
  on.exit(unlink(copy$folder, recursive = TRUE))
  functions_of(copy$space)
})
tests <- Filter(function(test) is.null(problem_of(list(shared = test$shared, code = bquote(stopifnot(.(test$when)))))), tests)

listed <- character(0)
if (file.exists(file.path(here, "untested.tsv"))) {
  lines <- strsplit(grep("^[^#]", readLines(file.path(here, "untested.tsv"), encoding = "UTF-8"), value = TRUE), "\t")
  listed <- vapply(Filter(function(x) x[[1]] == SOURCE, lines), `[`, "", 2)
}

problems <- character(0)
bugs <- character(0)
callers <- list()
for (i in seq_along(tests)) {
  seen <- new.env()
  tests[[i]]$seconds <- system.time(said <- problem_of(tests[[i]], seen = seen))[["elapsed"]]
  label <- paste0(tests[[i]]$file, ": ", tests[[i]]$name)
  if (!is.null(tests[[i]]$known_bug)) {
    if (is.null(said)) problems <- c(problems, paste0("Fixed, so take known_bug away: ", label)) else bugs <- c(bugs, tests[[i]]$known_bug)
    next
  }
  if (!is.null(said)) problems <- c(problems, paste0("FAIL ", label, "\n     ", said))
  for (name in ls(seen, all.names = TRUE)) callers[[name]] <- c(callers[[name]], i)
}
failed <- length(problems) > 0
problems <- c(problems, sprintf("%s: %s() isn't called by any test", SOURCE, setdiff(all_functions, c(names(callers), listed))),
              sprintf("untested.tsv lists %s(), which doesn't exist", setdiff(listed, all_functions)))

weak <- character(0)
if (prove && !failed) {
  notices <- function(name) {
    order <- callers[[name]][order(vapply(tests[callers[[name]]], function(t) t$seconds, 0))]
    for (i in order) if (!is.null(problem_of(tests[[i]], broken = name))) return(TRUE)
    FALSE
  }
  # Side by side, and first once more without a broken function: if that fails, a failure says nothing
  each <- function(x, f) unlist(parallel::mclapply(x, f, mc.cores = max(1, parallel::detectCores(), na.rm = TRUE)))
  if (!all(each(tests, function(test) identical(is.null(problem_of(test)), is.null(test$known_bug))))) {
    problems <- c(problems, "The tests fail when they run a second time, so --prove can't tell anything")
  }
  weak <- names(callers)[!(each(names(callers), notices) %in% TRUE)]
  problems <- c(problems, sprintf("%s: %s() can do nothing, and no test notices", SOURCE, setdiff(weak, listed)),
                sprintf("untested.tsv lists %s(), which is tested now", setdiff(intersect(listed, names(callers)), weak)))
}

if (length(problems)) cat(problems, sep = "\n")
name <- sub("^run_(.*)\\.sh$", "\\1", c(list.files(root, "^run_.*\\.sh$"), basename(root))[[1]])
cat("\n", name, ": ", length(tests), " tests in R, ", length(callers) - length(weak), " of ", length(all_functions), " report functions tested",
    if (prove && length(problems) == 0) ", and each proven to matter", if (length(listed)) paste0(", ", length(listed), " listed as untested"), "\n", sep = "")
if (length(bugs)) cat(paste("Known bug:", bugs), sep = "\n")
quit(status = as.integer(length(problems) > 0))
