#' Exercise Git, baseline and SARIF modes through the command line.
#' @return Invisible success after privacy, exit code and coverage checks.
source_checks <- function() {
  root <- tempfile("source space ")
  stopifnot(dir.create(root, mode = "0700"))
  on.exit(unlink(root, recursive = TRUE, expand = FALSE), add = TRUE)
  stopifnot(all(file.copy(
    c("guard.so", "triage.R", "R"),
    root,
    recursive = TRUE
  )))
  previous <- setwd(root)
  on.exit(setwd(previous), add = TRUE, after = FALSE)
  letters_only <- function(n) {
    paste(sample(c(letters, LETTERS, 0:9), n, TRUE), collapse = "")
  }
  set.seed(77120)
  # Built at run time so no source file contains a secret-shaped string.
  values <- replicate(4, letters_only(30))
  run <- function(args, status, folder = "inputs/app") {
    code <- system2(
      file.path(R.home("bin"), "Rscript"),
      c("--vanilla", "triage.R", args[1], shQuote(folder), args[-1]),
      env = paste0("R_LIBS=", shQuote(paste(.libPaths(), collapse = ":"))),
      stdout = "output",
      stderr = "errors"
    )
    out <- readLines("output")
    for (value in values) {
      stopifnot(!any(grepl(value, c(out, readLines("errors")), fixed = TRUE)))
    }
    if (code != status) {
      stop("unexpected status ", code, " for ", args[1])
    }
    out
  }
  git <- function(...) {
    code <- system2(
      "git",
      c(
        "-C inputs/app -c user.name=test -c user.email=test@example.invalid",
        "-c commit.gpgsign=false",
        ...
      ),
      env = c("GIT_CONFIG_NOSYSTEM=1", "GIT_CONFIG_GLOBAL=/dev/null"),
      stdout = FALSE,
      stderr = FALSE
    )
    stopifnot(code == 0L)
  }
  dir.create("inputs/app/src", recursive = TRUE)
  # Without a repository here, Git must not climb to an outer checkout.
  run("staged", 2)
  git("init -q --template=")
  line <- function(value) paste0("service_token = '", value, "'")
  writeLines(c("a", line(values[1]), "b"), "inputs/app/src/one file.py")
  run("staged", 0)
  git("add .")
  staged <- run(c("staged", "--paths"), 1)
  stopifnot(any(grepl("src/one file.py:2$", staged)))
  git("commit -q -m first")
  run("staged", 0)

  # A removed value is gone from the tree and still present in history.
  writeLines(
    c("a", "b", "c", paste0("++ b/fake\n@@ -1 +1 @@ ", line(values[2]))),
    "inputs/app/src/one file.py"
  )
  git("add .")
  git("commit -q -m second")
  run("repo", 1)
  past <- run(c("history", "--paths"), 1)
  stopifnot(
    sum(grepl("src/one file.py:", past, fixed = TRUE)) == 2,
    any(grepl("[0-9a-f]{12} src/one file.py:2$", past)),
    # The content that imitates a diff header keeps its true position.
    any(grepl("[0-9a-f]{12} src/one file.py:5$", past))
  )

  # A repository may not run its own programs during a scan.
  writeLines(
    c("#!/bin/sh", "touch ran-hook", "cat"),
    "inputs/app/program"
  )
  Sys.chmod("inputs/app/program", "0755")
  for (key in c("diff.external", "core.fsmonitor", "gpg.program")) {
    git("config", key, "./program")
  }
  git("config log.showSignature true")
  git("config diff.x.textconv ./program")
  git("config diff.noprefix true")
  dir.create("inputs/app/.git/info")
  writeLines("*.py diff=x", "inputs/app/.git/info/attributes")
  again <- run(c("history", "--paths"), 1)
  stopifnot(
    identical(again, past),
    !length(list.files(".", "ran-hook", recursive = TRUE, all.files = TRUE))
  )
  unlink("inputs/app/program")

  # A reviewed finding stays quiet, a moved one too, a replaced one does not.
  file <- "inputs/app/src/one file.py"
  writeLines(line(values[3]), file)
  store <- run(c("repo", "--write-baseline"), 0)
  stopifnot(length(store) == 2, !any(grepl("one file", store)))
  writeLines(store, "inputs/known")
  against <- c("repo", "--baseline", "inputs/known")
  stopifnot(any(grepl("known_in_baseline 1", run(against, 0))))
  writeLines(c("moved", "down", line(values[3])), file)
  run(against, 0)
  git("add .")
  run(c("staged", "--baseline", "inputs/known"), 0)
  writeLines(rep(line(values[3]), 2), file)
  stopifnot(any(grepl("known_in_baseline 1", run(against, 1))))
  writeLines(line(values[4]), file)
  run(against, 1)
  # Key blocks open with the same line, so the check uses the next lines.
  edge <- function(word) paste0("-----", word, " PRIVATE KEY-----")
  block <- function(body) c(edge("BEGIN"), body, edge("END"))
  writeLines(block(values[1:2]), file)
  writeLines(run(c("repo", "--write-baseline"), 0), "inputs/known")
  run(against, 0)
  writeLines(block(values[3:4]), file)
  run(against, 1)
  writeLines("secret-triage-baseline 1 zz", "inputs/known")
  run(against, 2)

  # Binary files break coverage unless the caller accepts them by name.
  writeLines(line(values[3]), file)
  writeBin(as.raw(c(0x89, 0x50, 0x00)), "inputs/app/logo.png")
  run("repo", 2)
  stopifnot(any(grepl(
    "binary_not_scanned 1",
    run(c("repo", "--allow-binary"), 1)
  )))
  git("add .")
  run("staged", 2)
  run(c("staged", "--allow-binary"), 1)
  unlink("inputs/app/logo.png")

  # One overlong line must not hide the rest of its file.
  writeLines(c(strrep("a", 5000), line(values[3])), file)
  stopifnot(any(grepl("INCOMPLETE.*findings 1", run("repo", 2))))
  writeLines(line(values[3]), file)

  sarif <- jsonlite::fromJSON(run(c("repo", "--sarif"), 1), FALSE)
  result <- sarif$runs[[1]]$results[[1]]
  place <- result$locations[[1]]$physicalLocation
  stopifnot(
    sarif$version == "2.1.0",
    length(sarif$runs[[1]]$results) == 1,
    place$artifactLocation$uri == "src/one%20file.py",
    place$region$startLine == 1,
    result$level == "error"
  )
  unlink("inputs/app/src", recursive = TRUE)
  empty <- jsonlite::fromJSON(run(c("repo", "--sarif"), 0), FALSE)
  stopifnot(identical(empty$runs[[1]]$results, list()))
  cat("Staged, history, baseline, binary and SARIF modes passed\n")
}
source_checks()
