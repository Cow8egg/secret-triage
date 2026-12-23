.libPaths(c(".library", .libPaths()))
for (file in list.files("R", "[.]R$", full.names = TRUE)) {
  source(file)
}

# The two Rattle outputs must agree with direct calls against this fitted tree.
splits <- lapply(c("train", "validation", "final"), examples)
for (field in c("group", "family")) {
  ids <- unlist(lapply(splits, function(s) unique(s[[field]])))
  stopifnot(!anyDuplicated(ids))
}
tree <- train_tree(splits[[1]], splits[[2]])
stopifnot(identical(
  names(tree$variable.importance) %in% predictors,
  rep(TRUE, length(tree$variable.importance))
))
final <- splits[[3]]
test <- final[final$found, ]
result <- evaluate(tree, final)
actual <- test$label
predicted <- predict(tree, test[, predictors], type = "class")
stopifnot(
  identical(
    result$rules,
    trimws(capture.output(rattle::asRules(tree)), which = "right")
  ),
  identical(head(result$rules, -1), readLines("docs/rules.txt")),
  identical(
    result$confusion,
    rattle::errorMatrix(actual, predicted, count = TRUE)
  ),
  all(result$confusion[, 1:2] == matrix(c(97, 5, 8, 70), 2)),
  sum(!final$found & final$label == "review") == 15,
  result$baseline == 4,
  result$model == 20
)
cat("Rattle rules, independent counts, family isolation and top 20 passed\n")

fixture <- sandbox()
stopifnot(
  nchar(fixture$text) == 52000L,
  length(unique(fixture$values)) == 40,
  all(vapply(fixture$values, grepl, logical(1), x = fixture$text, fixed = TRUE))
)
for (model in list(tree, NULL)) {
  counts <- challenge(model, fixture)
  stopifnot(
    counts[["missed"]] == 0,
    counts[["remaining"]] == 0,
    counts[["reviewed"]] == 220,
    counts[["last_required"]] == if (is.null(model)) 150 else 60
  )
}
fixture$planted <- c(
  fixture$planted,
  which(!seq_len(400) %in% fixture$planted)[1]
)
fixture$values <- c(fixture$values, "queue")
stopifnot(challenge(tree, fixture)[["remaining"]] > 0)
stopifnot(
  length(detect('{"token": "xx", "password": "yy"}')) == 2,
  length(detect("-----BEGIN RSA PRIVATE KEY-----")) == 1,
  length(detect(paste("Bearer", paste(letters, collapse = "")))) == 1
)
cat("Both 52,000-character drills and negative control passed\n")

#' Check all output bytes, including logs, binary artifacts and scratch files.
#' @param root Isolated disposable test directory.
#' @param input Sole path excluded from the inspection.
#' @param marker Generated unusable canary.
#' @return TRUE on any leak. Never print the marker or its location.
leaked <- function(root, input, marker) {
  paths <- list.files(
    root,
    recursive = TRUE,
    all.files = TRUE,
    full.names = TRUE
  )
  for (path in setdiff(paths, input)) {
    if (nzchar(Sys.readlink(path))) {
      next
    }
    if (grepl(marker, path, fixed = TRUE)) {
      return(TRUE)
    }
    data <- readBin(path, "raw", n = file.size(path))
    if (length(grepRaw(marker, data, fixed = TRUE))) return(TRUE)
  }
  FALSE
}

#' Exercise the child CLI in a clean path containing spaces.
#' @return Invisible success after privacy, fallback and failure checks.
privacy <- function() {
  root <- tempfile("review space ")
  stopifnot(dir.create(root, mode = "0700"))
  on.exit(unlink(root, recursive = TRUE, expand = FALSE), add = TRUE)
  stopifnot(all(file.copy(
    c("guard.so", "triage.R", "R"),
    root,
    recursive = TRUE
  )))
  previous <- setwd(root)
  on.exit(setwd(previous), add = TRUE, after = FALSE)
  dir.create("inputs")
  dir.create("tmp")
  # demo() resets R's seed, so use fresh operating-system entropy here.
  random <- file("/dev/urandom", "rb", raw = TRUE)
  marker <- paste0(
    "unusable-",
    paste(readBin(random, "raw", 20), collapse = "")
  )
  close(random)
  input <- file.path("./inputs", marker)
  writeLines(paste0("service_token=", marker), input)
  writeLines(marker, "control")
  if (!leaked(".", input, marker)) {
    stop("control failed")
  }
  unlink("control")
  run <- function(args, status, expected) {
    code <- system2(
      file.path(R.home("bin"), "Rscript"),
      c("--vanilla", "triage.R", args),
      env = c(
        "TMPDIR=tmp",
        paste0("R_LIBS=", shQuote(paste(.libPaths(), collapse = ":")))
      ),
      stdout = "output",
      stderr = "errors"
    )
    if (leaked(".", input, marker)) {
      stop("privacy check failed")
    }
    if (
      code != status ||
        (nzchar(expected) &&
          !any(grepl(expected, readLines("output"), fixed = TRUE)))
    ) {
      stop("unexpected child status or sanitized report")
    }
    readLines("output")
  }
  findings <- run(c("scan", "inputs", "--locations"), 1, "findings 1")
  stopifnot(
    any(grepl("ordering tree", findings)),
    any(grepl("line 1", findings))
  )
  # The feedback event and JSON report must also be free of canary bytes.
  json <- run(c("repo", "inputs", "--json", "--feedback"), 1, '"findings":1')
  code <- jsonlite::fromJSON(json)$items$pattern[1]
  run(
    c("repo", "inputs", "--json", "--feedback", "--label", code, "sensitive"),
    1,
    '"labels":1'
  )
  run(c("repo", "inputs", "--json", "--feedback", "--undo"), 1, '"labels":0')
  writeLines("ordinary text", "clean")
  run(c("scan", "clean", "--no-model"), 0, "findings 0")
  writeBin(as.raw(c(0x00, 0x20)), "inputs/binary")
  writeBin(as.raw(0xff), "inputs/invalid")
  writeLines(strrep("a", 4097), "inputs/huge")
  writeBin(rep(charToRaw("a\n"), 2097153), "inputs/over")
  stopifnot(file.symlink("../clean", "inputs/link"))
  # An unreadable file cannot be inspected by the leak checker. Test it as
  # an empty file, then restore read access immediately after child execution.
  file.create("inputs/denied")
  Sys.chmod("inputs/denied", "0000")
  code <- system2(
    file.path(R.home("bin"), "Rscript"),
    c("--vanilla", "triage.R", "scan", "inputs", "--no-model"),
    env = "TMPDIR=tmp",
    stdout = "partial",
    stderr = "partial-errors"
  )
  Sys.chmod("inputs/denied", "0600")
  if (leaked(".", input, marker)) {
    stop("partial output leak")
  }
  stopifnot(
    code == 2,
    any(grepl("INCOMPLETE.*skipped 6 findings 1", readLines("partial")))
  )
  unlink("inputs/over")
  writeLines("ordinary", "tmp/denied")
  run(c("scan", "../outside", "--no-model"), 2, "INCOMPLETE")
  run(c("scan", "/", "--no-model"), 2, "INCOMPLETE")
  stopifnot(file.symlink("tmp", "alias"))
  run(c("scan", "alias/denied", "--no-model"), 2, "INCOMPLETE")
  writeLines(paste0("secret=", strrep("x", 40)), "low")
  low <- run(c("scan", "low", "--locations"), 1, "findings 1")
  stopifnot(any(grepl("line 1", low)))
  dir.create("tests")
  writeLines('password="dummy-value"', "tests/secret_scan.R")
  run(c("repo", "tests", "--json"), 1, '"attention":1')
  dir.create("live")
  writeLines('password="dummy-value"', "live/config")
  run(c("repo", "live", "--json"), 1, '"tier":"sensitive"')
  # A person may have picked "dummy-value" as a real password, so it needs a
  # look. A machine-issued token cannot be "dummy-value".
  writeLines('api_token="dummy-value"', "tests/secret_scan.R")
  run(c("repo", "tests", "--json"), 1, '"attention":0')
  run("export", 0, "")
  stopifnot(file.rename("R/field.csv", "missing"))
  fallback <- run(
    c("scan", "low", "--locations"),
    1,
    "ordering rules (fallback)"
  )
  stopifnot(identical(low[-1], fallback[-1]))
  cat("Canary, limits, boundaries, exit codes and missing model passed\n")
}
privacy()

source("tests/review.R")
source("tests/sources.R")
source("tests/evaluation.R")
