#' Reduce the fetched corpus to coarse, value-free rows for one split.
#'
#' Usage from the checkout root, after fetch.py:
#'   Rscript --vanilla evaluation/extract.R CORPUS tuning|heldout OUTPUT.csv
#' Rows count places with the same project ordinal, patterns, label and
#' Gitleaks result. No value, path, line number or repository name is written.
args <- commandArgs(TRUE)
stopifnot(length(args) == 3L, args[2] %in% c("tuning", "heldout"))
.libPaths(c(".library", .libPaths()))
source("R/detect.R")
source("R/scan.R")
source("R/ladder.R")
root <- file.path(args[1], args[2])
labels <- read.csv(
  file.path(args[1], "labels.csv"),
  colClasses = "character",
  encoding = "UTF-8"
)
labels <- labels[labels$split == args[2], ]
labels$first <- as.integer(labels$first)
labels$last <- as.integer(labels$last)

# Redaction keeps values out of the report. Only positions are read from it.
report <- tempfile(fileext = ".json")
status <- system2(
  "gitleaks",
  c(
    "dir",
    shQuote(root),
    "--report-format json --redact=100 --no-banner --ignore-gitleaks-allow",
    "--exit-code 0 --log-level error --report-path",
    shQuote(report)
  )
)
stopifnot(status == 0L)
leaks <- jsonlite::fromJSON(report)[c("File", "StartLine", "EndLine")]
unlink(report)
leaks$File <- substring(leaks$File, nchar(root) + 2L)

#' Merge overlapping labelled spans so one secret counts once.
#' @param rows Rows of one file that carry the label T.
#' @return Two-column matrix of first and last lines.
spans <- function(rows) {
  rows <- rows[order(rows$first, rows$last), ]
  out <- NULL
  for (i in seq_len(nrow(rows))) {
    n <- NROW(out)
    if (n && rows$first[i] <= out[n, 2]) {
      out[n, 2] <- max(out[n, 2], rows$last[i])
    } else {
      out <- rbind(out, c(rows$first[i], rows$last[i]))
    }
  }
  out
}

#' Describe every place in one file: labelled real spans, then other lines.
#' @param path File name relative to the split, starting with its project.
#' @param rows Labels for that file.
#' @param leak Gitleaks positions for that file.
#' @return Coarse rows, or NULL when nothing was labelled real or reported.
places <- function(path, rows, leak) {
  full <- file.path(root, path)
  local <- sub("^[^/]*/", "", path)
  found <- if (file.size(full) <= file_limit) {
    parse_bytes(
      readBin(full, "raw", file.size(full)),
      1L,
      1e6,
      grepl(fixture_path, local, ignore.case = TRUE),
      grepl(production_path, local, ignore.case = TRUE)
    )$hits
  }
  line <- vapply(found, function(h) h$line, integer(1))
  code <- if (length(found)) do.call(paste0, context_rows(found))
  real <- spans(rows[rows$label == "T", ])
  span <- function(at) {
    index <- rep(0L, length(at))
    for (i in seq_len(NROW(real))) {
      index[at >= real[i, 1] & at <= real[i, 2]] <- i
    }
    index
  }
  # A place is a span index, or a negative line number outside every span.
  name <- function(at) ifelse(span(at) > 0L, span(at), -at)
  spot <- if (length(line)) name(line) else integer()
  other <- unlist(Map(seq.int, leak$StartLine, leak$EndLine))
  leaked <- if (length(other)) {
    starts <- name(leak$StartLine)
    unique(c(starts, span(other)[span(other) > 0L]))
  } else {
    integer()
  }
  all <- unique(c(seq_len(NROW(real)), spot, leaked))
  if (!length(all)) {
    return(NULL)
  }
  label <- vapply(
    all,
    function(at) {
      if (at > 0L) {
        return("T")
      }
      here <- rows$label[rows$first <= -at & rows$last >= -at]
      if ("X" %in% here) {
        "X"
      } else if (length(here)) {
        "F"
      } else {
        "unlabelled"
      }
    },
    ""
  )
  data.frame(
    project = sub("/.*", "", path),
    label = label,
    gitleaks = as.integer(all %in% leaked),
    patterns = vapply(
      all,
      function(at) paste(sort(unique(code[spot == at])), collapse = "+"),
      ""
    )
  )
}

file <- paste(labels$project, labels$file, sep = "/")
rows <- split(labels, file)
leaks <- split(leaks, factor(leaks$File, names(rows)))
result <- parallel::mcmapply(
  places,
  names(rows),
  rows,
  leaks,
  SIMPLIFY = FALSE,
  mc.cores = parallel::detectCores(),
  mc.preschedule = FALSE
)
broken <- vapply(result, inherits, logical(1), what = "try-error")
stopifnot(length(result) == length(rows), !any(broken))
result <- do.call(rbind, result)
result$project <- match(result$project, sort(unique(labels$project)))
result$n <- 1L
result <- aggregate(n ~ project + label + gitleaks + patterns, result, sum)
result <- result[do.call(order, result), ]
write.csv(result, args[3], row.names = FALSE, quote = FALSE)
cat("places", sum(result$n), "rows", nrow(result), "\n")
