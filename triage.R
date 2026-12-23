#' Run a synthetic challenge, evaluate the model or scan a selected path.
#' @param args Command-line arguments, with no credential values.
#' @return Status 0 for demo success or clean scan, 1 for findings, 2 on failure.
main <- function(args) {
  if (identical(args, "--help")) {
    cat(
      "Rscript --vanilla triage.R [demo] [--no-model]\n",
      "Rscript --vanilla triage.R scan|repo RELATIVE_PATH [--locations] [--no-model]\n",
      "Rscript --vanilla triage.R evaluate | export | benchmark\n",
      "Example: Rscript --vanilla triage.R scan inputs/config --locations\n",
      "Exit 0 clean or successful demo/evaluation, 1 findings, 2 incomplete or failed.\n",
      "Locations are file ordinals and line numbers. Rules never hide findings.\n",
      sep = ""
    )
    return(0L)
  }
  .libPaths(c(".library", .libPaths()))
  source("R/detect.R")
  source("R/scan.R")
  source("R/demo.R")
  disabled <- "--no-model" %in% args
  locations <- "--locations" %in% args
  args <- args[!args %in% c("--locations", "--no-model")]
  if (!length(args)) {
    args <- "demo"
  }
  command <- args[1]
  stopifnot(
    command %in% c("demo", "benchmark", "evaluate", "export", "scan", "repo"),
    length(args) == if (command %in% c("scan", "repo")) 2L else 1L,
    !locations || command %in% c("scan", "repo")
  )
  tree <- if (!disabled) {
    tryCatch(
      {
        source("R/model.R")
        train_tree()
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
  cat(if (is.null(tree)) "ordering rules (fallback)" else "ordering tree", "\n")
  if (command %in% c("scan", "repo")) {
    return(report(scan_path(args[2], command == "repo"), tree, locations))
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
