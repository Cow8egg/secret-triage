# Verify both independent and deliberately ambiguous examples.
models <- train_ladder()
stopifnot(identical(
  vapply(models, function(m) as.integer(m$frame$n[1]), integer(1)),
  c(96L, 192L, 336L)
))
stress <- adversarial()
ranks <- tiers(stress[-1], models)
stopifnot(all(
  table(stress$actual, ranks$tier) == matrix(c(40, 0, 20, 79, 40, 21), 2)
))
held <- transfer_cases()
prediction <- tiers(held[-1], models)
stopifnot(all(
  table(held$actual, prediction$tier) == matrix(c(30, 15, 0, 45, 15, 15), 2)
))
# A bad label on a provider-shaped, production, or high-entropy case must
# leave the candidate visible, even with repeated feedback.
bad_votes <- paste0(unique(ranks$pattern), "d")
poison <- tiers(stress[-1], models, rep(bad_votes, 5))
stopifnot(all(poison$tier[ranks$tier == "sensitive"] == "sensitive"))
cat("Curriculum, transfer errors and protected-shape checks passed\n")

#' Exercise the feature-only feedback store under a disposable working directory.
#' @return Invisible success, or an assertion error without any raw values.
feedback_checks <- function() {
  dyn.load("guard.so")
  root <- tempfile("label space ")
  stopifnot(dir.create(root, mode = "0700"))
  on.exit(unlink(root, recursive = TRUE, expand = FALSE), add = TRUE)
  previous <- setwd(root)
  on.exit(setwd(previous), add = TRUE, after = FALSE)
  read_log <- function() corrections(TRUE, character(), character())
  demo <- review_demo()
  update <- function(...) queue_report(demo, tree, TRUE, TRUE, c(...))
  first <- update()
  by_line <- function(records, n) {
    records$items[[which(
      vapply(records$items, function(item) item$line, integer(1)) == n
    )]]
  }
  code <- by_line(first, 3)$pattern
  corrected <- update("--label", code, "dummy")
  path <- ".triage-demo-feedback"
  stopifnot(
    first$attention == 5L,
    corrected$attention == 4L,
    corrected$findings == 7L,
    by_line(corrected, 3)$tier == "likely_dummy",
    as.integer(file.info(path)$mode) == 384L,
    file.size(path) == 13L,
    identical(read_log(), paste0(code, "d")),
    identical(update(), corrected),
    !length(corrections(FALSE, character(), character())),
    identical(queue_report(demo, tree, TRUE, FALSE, character()), first)
  )
  # Different value, same weak shape. No value or path identity is needed.
  other <- detect("mock password=plain-unit-only")
  shared <- tiers(context_rows(other), models, read_log())
  stopifnot(shared$pattern == code, shared$tier == "likely_dummy")
  # Compare-and-swap prevents a stale reviewer from discarding newer events.
  stopifnot(
    is.null(.Call("feedback_log", TRUE, raw(), raw())),
    length(read_log()) == 1L
  )
  conflict <- update("--label", code, "sensitive")
  stopifnot(
    by_line(conflict, 3)$tier == "sensitive",
    identical(update("--undo"), corrected),
    identical(update("--undo"), first)
  )
  failed <- function(expr) {
    inherits(try(force(expr), silent = TRUE), "try-error")
  }
  stopifnot(
    failed(update("--undo")),
    failed(update("--label", "0", "dummy")),
    failed(update("--label", code, "discard"))
  )
  demo$skipped <- 1L
  stopifnot(failed(update("--label", code, "dummy")), file.size(path) == 0L)
  writeLines("bad-input", path)
  stopifnot(failed(read_log()))
  writeLines(rep(paste0(code, "d"), 256), path)
  stopifnot(failed(corrections(TRUE, code, c("--label", code, "dummy"))))
  Sys.chmod(path, "0644")
  stopifnot(failed(read_log()))
  stopifnot(
    file.rename(path, "target"),
    file.symlink("target", path),
    failed(read_log())
  )
  cat(
    "Reviewer transfer, isolation, undo, stale write and malformed state passed\n"
  )
}
feedback_checks()

# A known correction can help an entire group, or hurt a mixed group.
# These are retrospective drills and must not enter the untouched metrics.
recovered <- tiers(held[-1], models, "03101010010s")
stopifnot(
  sum(held$actual == "sensitive" & recovered$tier == "likely_dummy") == 0
)
collision <- tiers(stress[-1], models, "03211010000d")
stopifnot(
  sum(stress$actual == "sensitive" & collision$tier == "likely_dummy") == 19
)
stopifnot(curriculum() == 0L)
