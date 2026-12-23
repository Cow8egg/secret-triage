# A baseline records reviewed findings so only new ones fail a build.
# Each row holds two salted digests:
#   16 digits for the file path, detector family and coarse pattern
#    2 digits for the value, so 1 in 256 of all possible values shares it
# The second digest notices a replaced value. It cannot confirm a guess.
# Line numbers are absent, so moving code does not reopen a finding.

#' Describe findings for storage or comparison.
#' @param hits Findings that carry a path and a value check.
#' @return One text row per finding.
baseline_rows <- function(hits) {
  data <- context_rows(hits)
  # Context flags depend on where the project is mounted, so leave them out.
  code <- do.call(paste0, data[setdiff(all_fields, c("fixture", "production"))])
  vapply(
    seq_along(hits),
    function(i) {
      h <- hits[[i]]
      place <- paste(h$path, h$category, code[i], sep = "\n")
      paste(digest_text("place", place, 16L), h$check)
    },
    ""
  )
}

#' Pick a fresh salt so two baselines cannot be compared with each other.
#' @return Sixteen random bytes as text.
new_salt <- function() {
  random <- file("/dev/urandom", "rb", raw = TRUE)
  on.exit(close(random))
  paste(readBin(random, "raw", 16L), collapse = "")
}

#' Print a baseline for the current findings.
#' @param hits Findings, possibly none.
#' @return Invisible NULL.
write_baseline <- function(hits) {
  cat("secret-triage-baseline 1", seal$salt, "\n")
  if (length(hits)) {
    cat(sort(baseline_rows(hits), method = "radix"), sep = "\n")
  }
  invisible(NULL)
}

#' Read a baseline through the same guard as scanned files.
#' @param path Relative path under this folder.
#' @return Accepted rows. Sets the salt for the scan that follows.
read_baseline <- function(path) {
  dyn.load("guard.so")
  bytes <- .Call("inspect_entry", path, file_limit, 16384L)
  stopifnot(is.raw(bytes), !any(bytes == as.raw(0)))
  lines <- strsplit(rawToChar(bytes), "\n", fixed = TRUE)[[1]]
  header <- "^secret-triage-baseline 1 ([0-9a-f]{32}) ?$"
  stopifnot(
    length(lines) > 0L,
    grepl(header, lines[1]),
    all(grepl("^[0-9a-f]{16} [0-9a-f]{2}$", lines[-1]))
  )
  seal$salt <- sub(header, "\\1", lines[1])
  lines[-1]
}

#' Mark findings that the baseline already contains.
#' @param hits Current findings.
#' @param accepted Rows from read_baseline. Each row covers one finding only.
#' @return Logical vector.
known_findings <- function(hits, accepted) {
  if (!length(hits)) {
    return(logical())
  }
  rows <- baseline_rows(hits)
  # A second copy of a reviewed value is a new finding.
  copy <- ave(seq_along(rows), rows, FUN = seq_along)
  allowed <- as.numeric(table(factor(accepted, unique(rows)))[rows])
  copy <= allowed
}
