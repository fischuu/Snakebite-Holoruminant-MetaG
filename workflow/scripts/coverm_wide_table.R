#!/usr/bin/env Rscript
# One method of the CoverM tables of all libraries as one table: a row per sequence (MAG or contig), and a column
# per library, named after its file.
#
#   coverm_wide_table.R <output.tsv> <method> <all methods, with commas> <library>.tsv [<library>.tsv ...]
#
# CoverM writes one table per library with the sequence and one column per method, in the order the methods were
# given to it (third argument). Only the files named here are read, so the table of a library that is no longer in the
# sample sheet doesn't get in. The columns are in the order of the file names, as they always were. The row
# "unmapped", which CoverM adds for relative_abundance, is kept for that method only: for the others it has no value.

suppressPackageStartupMessages({
  library(readr)
  library(dplyr)
})

arguments <- commandArgs(trailingOnly = TRUE)
if (length(arguments) < 4) {
  stop("Usage: coverm_wide_table.R <output.tsv> <method> <all methods, with commas> <library>.tsv [<library>.tsv ...]")
}
output <- arguments[1]
method <- arguments[2]
methods <- strsplit(arguments[3], ",", fixed = TRUE)[[1]]
library_tables <- arguments[-(1:3)]
# The same order on every computer: by the bytes of the name, and not by the language that is set
library_tables <- library_tables[order(basename(library_tables), method = "radix")]
if (!method %in% methods) {
  stop("The method ", method, " is not one of those that CoverM ran with: ", paste(methods, collapse = ", "))
}

# One library: the sequences and the column of the method
read_library <- function(path) {
  library_name <- tools::file_path_sans_ext(basename(path))
  table <- read_tsv(path, skip = 1, col_names = FALSE, col_types = cols(X1 = col_character()), na = "NA", progress = FALSE)
  if (ncol(table) != length(methods) + 1) {
    stop(
      path, " has ", ncol(table), " columns, but the sequence and one column for each of ", length(methods),
      " methods (", paste(methods, collapse = ", "), ") would be ", length(methods) + 1,
      ". It may be from a run with other methods: delete it and start the pipeline again."
    )
  }
  values <- table[[1 + match(method, methods)]]
  keep <- !(table[[1]] == "unmapped" & is.na(values))
  tibble(sequence_id = table[[1]][keep], !!library_name := values[keep])
}

# CoverM lists the same sequences in the same order for every library, so the columns can be put next to each other.
# Only if a table differs are they joined by name, which needs much more memory with millions of contigs.
wide <- NULL
for (path in library_tables) {
  one <- read_library(path)
  if (is.null(wide)) {
    wide <- one
  } else if (identical(wide$sequence_id, one$sequence_id)) {
    wide[[names(one)[2]]] <- one[[2]]
  } else {
    message(basename(path), " has other sequences or another order than the tables before it: joining by name")
    wide <- full_join(wide, one, by = "sequence_id")
  }
}

write_tsv(wide, output)
message(method, ": ", nrow(wide), " sequences in ", length(library_tables), " libraries")
