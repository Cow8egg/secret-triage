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
  table(held$actual, prediction$tier) == matrix(c(30, 0, 0, 45, 15, 30), 2)
))
# A bad label on a provider-shaped, production, or high-entropy case must
# leave the candidate visible, even with repeated feedback.
bad_votes <- paste0(unique(ranks$pattern), "d")
poison <- tiers(stress[-1], models, rep(bad_votes, 5))
stopifnot(all(poison$tier[ranks$tier == "sensitive"] == "sensitive"))
# "mock" inside a password is weak evidence. Inside an issued token it is strong.
weak <- tiers(context_rows(detect("assert passwd=mock-7")), models)
strong <- tiers(context_rows(detect("assert api_token=mock-7")), models)
stopifnot(weak$tier == "uncertain", strong$tier == "likely_dummy")
# Under the former single-vote rule this mistake moved 19 sensitive examples.
blast <- vapply(
  1:2,
  function(times) {
    max(vapply(
      unique(ranks$pattern),
      function(code) {
        after <- tiers(stress[-1], models, rep(paste0(code, "d"), times))$tier
        sum(
          stress$actual == "sensitive" &
            after == "likely_dummy" &
            ranks$tier != "likely_dummy"
        )
      },
      0
    ))
  },
  0
)
cat("sensitive examples moved by the worst 1 and 2 dummy votes", blast, "\n")
stopifnot(blast[1] == 0)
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
  field <- setwd(previous)
  tree <- train_field()
  setwd(field)
  update <- function(..., preview = FALSE) {
    queue_report(demo, tree, TRUE, TRUE, c(...), preview)
  }
  first <- update()
  by_line <- function(records, n) {
    records$items[[which(
      vapply(records$items, function(item) item$line, integer(1)) == n
    )]]
  }
  code <- by_line(first, 3)$pattern
  trial <- update("--label", code, "dummy", preview = TRUE)
  stopifnot(
    trial$preview$moves == 0,
    trial$preview$needed == 1,
    !file.exists(".triage-demo-feedback")
  )
  once <- update("--label", code, "dummy")
  trial <- update("--label", code, "dummy", preview = TRUE)
  stopifnot(
    once$attention == 6L,
    trial$preview$moves == 1,
    trial$preview$needed == 0,
    identical(update(), once)
  )
  corrected <- update("--label", code, "dummy")
  path <- ".triage-demo-feedback"
  stopifnot(
    first$attention == 6L,
    corrected$attention == 5L,
    corrected$findings == 7L,
    by_line(corrected, 3)$tier == "likely_dummy",
    as.integer(file.info(path)$mode) == 384L,
    file.size(path) == 34L,
    identical(read_log(), rep(paste0(code, "d"), 2)),
    identical(update(), corrected),
    !length(corrections(FALSE, character(), character())),
    identical(queue_report(demo, tree, TRUE, FALSE, character()), first)
  )
  # Different value, same weak shape. No value or path identity is needed.
  other <- detect('mock api_key="plain-unit-only"')
  shared <- tiers(context_rows(other), models, read_log())
  stopifnot(shared$pattern == code, shared$tier == "likely_dummy")
  # The same text under a password name is another pattern and stays put.
  apart <- detect('mock password="plain-unit-only"')
  apart <- tiers(context_rows(apart), models, read_log())
  stopifnot(apart$pattern != code, apart$tier == "uncertain")
  # Compare-and-swap prevents a stale reviewer from discarding newer events.
  stopifnot(
    is.null(.Call("feedback_log", TRUE, raw(), raw())),
    length(read_log()) == 2L
  )
  conflict <- update("--label", code, "sensitive")
  stopifnot(
    by_line(conflict, 3)$tier == "sensitive",
    identical(update("--undo"), corrected),
    identical(update("--undo"), once),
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

# A known correction can help an entire group. Repeated mistakes can still
# hurt a mixed one. These drills must not enter the untouched metrics.
bucket <- unique(prediction$pattern[
  held$actual == "sensitive" & prediction$tier == "uncertain"
])
recovered <- tiers(held[-1], models, paste0(bucket, "s"))
stopifnot(all(recovered$tier[held$actual == "sensitive"] == "sensitive"))
stopifnot(curriculum() == 0L)
