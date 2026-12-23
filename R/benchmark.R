#' Exercise the real traversal on an isolated generated Git working tree.
#' @param tree Optional ordering tree from train_field.
#' @return Zero on full coverage. Any wrong location or skipped file fails.
benchmark <- function(tree) {
  path <- tempfile(pattern = "triage-bench-")
  # Create an unpredictable private root directly under the approved workspace.
  path <- basename(path)
  stopifnot(dir.create(path, mode = "0700"))
  on.exit(unlink(path, recursive = TRUE, expand = FALSE), add = TRUE)
  Sys.unsetenv(grep("^GIT_", names(Sys.getenv()), value = TRUE))
  status <- system2(
    "git",
    c("init", "-q", "--template=", path),
    env = c("GIT_CONFIG_NOSYSTEM=1", "GIT_CONFIG_GLOBAL=/dev/null"),
    stdout = FALSE,
    stderr = FALSE
  )
  stopifnot(status == 0L)
  set.seed(54683)
  locations <- sample.int(10, 500, replace = TRUE)
  numbers <- sample.int(180, 500, replace = TRUE)
  clean <- sprintf("job %03d accepted by scheduler for local execution", 1:200)
  patterns <- c(
    "service_token=%s",
    "Bearer %s",
    "https://guest:%s@local.invalid",
    "-----BEGIN PRIVATE KEY-----",
    "glpat-%s",
    "eyJ%s.%s.%s"
  )
  for (i in seq_len(500)) {
    dir <- file.path(path, sprintf("area-%03d/src", i))
    stopifnot(dir.create(dir, recursive = TRUE))
    for (j in seq_len(10)) {
      lines <- clean
      if (j == locations[i]) {
        value <- paste(
          sample(c(letters, LETTERS, 0:9), 24, TRUE),
          collapse = ""
        )
        type <- (i - 1L) %% length(patterns) + 1L
        lines[numbers[i]] <- switch(
          type,
          sprintf(patterns[1], value),
          sprintf(patterns[2], value),
          sprintf(patterns[3], value),
          patterns[4],
          sprintf(patterns[5], value),
          sprintf(patterns[6], value, value, value)
        )
      }
      writeLines(lines, file.path(dir, sprintf("part-%02d", j)))
    }
  }
  start <- proc.time()
  scan <- scan_path(path, TRUE)
  queue <- queue_report(scan, tree, FALSE, FALSE, character())
  elapsed <- proc.time() - start
  where <- vapply(scan$hits, function(h) h$file, integer(1))
  line <- vapply(scan$hits, function(h) h$line, integer(1))
  expected <- 1L + (0:499) * 12L + 2L + locations
  stopifnot(
    queue$findings == 500,
    queue$attention == 500,
    all(where == expected),
    all(line == numbers),
    scan$skipped == 0,
    scan$excluded == 1,
    scan$files == 5000
  )
  cat(
    "directories 1000 files",
    scan$files,
    "bytes",
    scan$bytes,
    "attention",
    queue$attention,
    "planted 500 located",
    length(where),
    "skipped",
    scan$skipped,
    "git_excluded",
    scan$excluded,
    "\n"
  )
  cat(
    "scan_and_rank_seconds",
    elapsed[["elapsed"]],
    "process_peak_MiB",
    round(.Call("peak_mib"), 1),
    "\n"
  )
  0L
}
