#' Run a synthetic challenge, evaluate the model or scan a selected path.
#' @param args Command-line arguments, with no credential values.
#' @return Status 0 for demo success or clean scan, 1 for findings, 2 on failure.
main <- function(args) {
  if (identical(args, "--help")) {
    cat(
      "Rscript --vanilla triage.R MODE RELATIVE_PATH [options]\n",
      "\n",
      "Modes\n",
      "  repo      working tree, without .git\n",
      "  staged    lines added to the Git index, for a pre-commit check\n",
      "  history   lines added in every reachable commit\n",
      "  scan      one file or folder, including .git\n",
      "Options\n",
      "  --paths            ranked list with file names and line numbers\n",
      "  --locations        ranked list with ordinals instead of names\n",
      "  --json | --sarif   machine-readable reports (SARIF names files)\n",
      "  --names            add file names to --json\n",
      "  --baseline FILE    count reviewed findings, report only new ones\n",
      "  --write-baseline   print a baseline of the current findings\n",
      "  --allow-binary     count binary files without failing coverage\n",
      "  --no-model         order with fixed rules\n",
      "  --feedback [--preview] [--label PATTERN dummy|sensitive | --undo]\n",
      "Synthetic checks\n",
      "  demo | evaluate | export | benchmark | review-demo | curriculum\n",
      "\n",
      "Exit 0 clean, 1 findings, 2 incomplete or failed. No value is printed.\n",
      sep = ""
    )
    return(0L)
  }
  .libPaths(c(".library", .libPaths()))
  source("R/detect.R")
  source("R/scan.R")
  source("R/demo.R")
  change <- character()
  at <- which(args %in% c("--label", "--undo"))
  if (length(at)) {
    stopifnot(length(at) == 1L)
    change <- args[at:length(args)]
    args <- head(args, at - 1L)
  }
  accepted <- NULL
  at <- which(args == "--baseline")
  if (length(at)) {
    stopifnot(length(at) == 1L, at < length(args))
    accepted <- args[at + 1L]
    args <- args[-c(at, at + 1L)]
  }
  flags <- grep("^--", args, value = TRUE)
  args <- args[!args %in% flags]
  views <- c("--locations", "--paths", "--json", "--sarif", "--write-baseline")
  view <- sub("--", "", intersect(flags, views), fixed = TRUE)
  switches <- c(
    "--no-model",
    "--feedback",
    "--preview",
    "--allow-binary",
    "--names"
  )
  stopifnot(all(flags %in% c(views, switches)), length(view) <= 1L)
  if (!length(view)) {
    view <- "counts"
  }
  disabled <- "--no-model" %in% flags
  feedback <- "--feedback" %in% flags
  preview <- "--preview" %in% flags
  binary <- "--allow-binary" %in% flags
  if (!length(args)) {
    args <- "demo"
  }
  command <- args[1]
  path_command <- command %in% c("scan", "repo", "staged", "history")
  reviewing <- path_command || command == "review-demo"
  named <- view %in%
    c("paths", "sarif", "write-baseline") ||
    "--names" %in% flags ||
    !is.null(accepted)
  stopifnot(
    reviewing ||
      command %in% c("demo", "benchmark", "evaluate", "export", "curriculum"),
    length(args) == if (path_command) 2L else 1L,
    reviewing || !length(setdiff(flags, "--no-model")),
    path_command || !(named || binary),
    !length(change) || feedback,
    !preview || length(change) == 3L,
    !"--names" %in% flags || view == "json"
  )
  tree <- if (!disabled) {
    tryCatch(
      {
        source("R/model.R")
        source("R/ladder.R")
        source("R/field.R")
        if (reviewing || command == "benchmark") train_field() else train_tree()
      },
      error = function(e) NULL
    )
  }
  if (command %in% c("evaluate", "export")) {
    if (is.null(tree)) {
      stop("model required")
    }
    if (command == "export") {
      stopifnot(dir.create("synthetic", mode = "0700"))
      for (split in c("train", "validation", "final")) {
        rows <- examples(split)
        write.csv(
          rows[rows$found, c(predictors, "label")],
          file.path("synthetic", paste0(split, ".csv")),
          row.names = FALSE
        )
      }
    } else {
      result <- evaluate(tree)
      cat(result$rules, sep = "\n")
      print(result$confusion)
      cat(
        "positives in first 20 | rules",
        result$baseline,
        "tree",
        result$model,
        "\n"
      )
    }
    return(0L)
  }
  if (!view %in% c("json", "sarif", "write-baseline")) {
    cat(
      if (is.null(tree)) "ordering rules (fallback)" else "ordering tree",
      "\n"
    )
  }
  if (reviewing || command == "curriculum" || command == "benchmark") {
    source("R/ladder.R")
  }
  if (command == "curriculum") {
    stopifnot(!is.null(tree))
    source("R/challenge.R")
    return(curriculum())
  }
  if (reviewing || command == "benchmark") {
    source("R/review.R")
  }
  if (reviewing) {
    if (view %in% c("json", "sarif")) {
      stopifnot(requireNamespace("jsonlite", quietly = TRUE))
    }
    if (named) {
      source("R/baseline.R")
      source("R/sarif.R")
      if (view == "write-baseline") {
        stopifnot(is.null(accepted))
        seal$salt <- new_salt()
      } else if (!is.null(accepted)) {
        accepted <- read_baseline(accepted)
      }
    }
    if (command %in% c("staged", "history")) {
      source("R/changes.R")
      scan <- scan_changes(args[2], command == "history", binary)
    } else if (path_command) {
      scan <- scan_path(args[2], command == "repo", named, binary)
    } else {
      if (feedback) {
        dyn.load("guard.so")
      }
      scan <- review_demo()
    }
    if (view == "write-baseline") {
      write_baseline(scan$hits)
      return(if (scan$skipped) 2L else 0L)
    }
    if (!is.null(accepted)) {
      known <- known_findings(scan$hits, accepted)
      scan$hits <- scan$hits[!known]
      scan$known <- sum(known)
    }
    queue <- queue_report(
      scan,
      tree,
      !path_command,
      feedback,
      change,
      preview,
      view %in% c("paths", "sarif") || "--names" %in% flags
    )
    return(emit_queue(scan, queue, view))
  }
  if (command == "benchmark") {
    source("R/benchmark.R")
    return(benchmark(tree))
  }
  counts <- challenge(tree)
  for (name in names(counts)) {
    cat(name, counts[[name]], "\n")
  }
  if (counts["missed"] || counts["remaining"]) {
    return(2L)
  }
  0L
}

options(warn = 2)
status <- tryCatch(main(commandArgs(TRUE)), error = function(e) {
  cat(
    "INCOMPLETE. Check --help, access, make guard.so and dependencies.\n",
    file = stderr()
  )
  2L
})
quit(save = "no", status = status)
