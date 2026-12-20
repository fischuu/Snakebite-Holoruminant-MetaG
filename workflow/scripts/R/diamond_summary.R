#!/usr/bin/env Rscript
# One table for all libraries (or assemblies) from the hits of DIAMOND against one database.
#
#   Rscript diamond_summary.R <names> <best hit only> <summary_a.tsv> <summary_b.tsv> <hits> [<hits> ...]
#
# <names> says how the name of a hit (column 2 of DIAMOND's table) is read:
#   families  "<protein>|<family>|<family>", as in CAZy. summary_a counts a hit in full for each of its families,
#             summary_b shares the one hit among them, so its sum is the number of hits. Parts with ".fasta" are the
#             name of a file and no family, and are left out.
#   whole     the name counts as it is, and the two tables are the same.
# <best hit only> is TRUE or FALSE: with TRUE, only the first hit of each read or protein counts.
#
# The tables have one row per feature and one column per file of hits, named after the file. A feature that a file
# doesn't have is NA there.

suppressPackageStartupMessages(library("data.table"))

read_hits <- function(file, best_hit_only) {
  # The names of the hits in one file of DIAMOND. A library without any hit has an empty file
  if (file.size(file) == 0) {
    return(character(0))
  }
  hits <- fread(file, header = FALSE, sep = "\t", stringsAsFactors = FALSE, showProgress = FALSE, select = 1:2)
  if (best_hit_only) {
    hits <- hits[!duplicated(hits$V1), ]
  }
  hits$V2
}

count_names <- function(names_of_hits, how) {
  # list(a, b): the counts of the features in one file, as named vectors
  if (how == "whole") {
    counts <- table(names_of_hits)
    counts <- setNames(as.numeric(counts), names(counts))
    return(list(a = counts, b = counts))
  }
  # Without the protein, which is in front of the first |
  families <- strsplit(sub("^[^|]*\\|(.*)", "\\1", names_of_hits), "\\|")
  families <- lapply(families, function(x) x[!grepl(".fasta", x)])
  each <- unlist(families)
  a <- table(each)
  a <- setNames(as.numeric(a), names(a))
  shares <- unlist(lapply(families, function(x) rep(1 / length(x), length(x))))
  b <- if (length(each) > 0) tapply(shares, each, sum) else numeric(0)
  list(a = a, b = setNames(as.numeric(b), names(b)))
}

one_table <- function(counts, columns) {
  # One row per feature and one column per file, from the counts of all files. NA where a file lacks a feature
  counts <- lapply(counts, function(x) x[nzchar(names(x))])
  features <- unique(unlist(lapply(counts, names)))
  values <- lapply(counts, function(x) {
    row <- setNames(rep(NA_real_, length(features)), features)
    row[names(x)] <- x
    row
  })
  wide <- do.call(rbind, values)
  if (is.null(wide)) {
    wide <- matrix(numeric(0), nrow = length(columns), ncol = 0)
  }
  rownames(wide) <- columns
  wide <- t(wide)
  # as.character: without any feature there are no row names, and the column would be missing
  data.frame(Feature = as.character(rownames(wide)), wide)
}

if (sys.nframe() == 0) {
  args <- commandArgs(trailingOnly = TRUE)
  if (length(args) < 5 || !args[1] %in% c("families", "whole") || !args[2] %in% c("TRUE", "FALSE")) {
    stop("Usage: diamond_summary.R families|whole TRUE|FALSE <summary_a.tsv> <summary_b.tsv> <hits> [<hits> ...]")
  }
  how <- args[1]
  best_hit_only <- args[2] == "TRUE"
  files <- args[-(1:4)]
  # In the order of the names, whatever order the files were given in
  files <- files[order(basename(files))]

  counts <- lapply(files, function(file) {
    cat("Summarising", file, "\n")
    count_names(read_hits(file, best_hit_only), how)
  })
  if (all(vapply(counts, function(x) length(x$a) == 0, logical(1)))) {
    cat("WARNING: none of the", length(files), "files has a hit, so the tables have no rows\n")
  }
  write.table(one_table(lapply(counts, `[[`, "a"), basename(files)), file = args[3], sep = "\t", quote = FALSE, row.names = FALSE)
  write.table(one_table(lapply(counts, `[[`, "b"), basename(files)), file = args[4], sep = "\t", quote = FALSE, row.names = FALSE)
  cat("Wrote", args[3], "and", args[4], "\n")
}
