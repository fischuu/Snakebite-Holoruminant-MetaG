#!/usr/bin/env Rscript
# One line per library with the summary of its Nonpareil curve. Libraries with too few reads for
# Nonpareil have an empty .npo file and are left out.
#
# Usage: nonpareil_summary.R <output.tsv> <library.npo> [<library.npo> ...]

suppressPackageStartupMessages({
  library(tidyverse)
  library(Nonpareil)
})

arguments <- commandArgs(trailingOnly = TRUE)
if (length(arguments) < 2) {
  stop("Usage: nonpareil_summary.R <output.tsv> <library.npo> [<library.npo> ...]")
}
output <- arguments[1]
# In the order of the names, whatever order the files were given in
curves <- sort(arguments[-1])
curves <- curves[file.size(curves) > 0]

# Nonpareil.set() stops without any curve, so write only the header then
if (length(curves) == 0) {
  message("WARNING: no library has a Nonpareil curve, so the summary is empty.")
  writeLines(paste(c("sample_id", "kappa", "C", "LR", "modelR", "LRstar", "diversity"), collapse = "\t"), output)
  quit(save = "no")
}

# If the coverage of a library is too low for a model, the summary of the set is a matrix of lists with
# empty cells, and as.data.frame() would lose all values, also those of the other libraries. So take the
# cells one by one. An empty cell becomes NA.
cells <- summary(Nonpareil.set(curves, plot = FALSE))
values <- matrix(
  sapply(cells, function(cell) if (length(cell) == 1) as.numeric(cell) else NA_real_),
  nrow = nrow(cells),
  dimnames = dimnames(cells)
)

summary_table <- as.data.frame(values)
write_tsv(rownames_to_column(summary_table, "sample_id"), output)
