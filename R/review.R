#' Read or atomically append/undo an explicit reviewer correction.
#' @param demo Use the isolated synthetic log.
#' @param patterns Pattern codes actually present in this complete scan.
#' @param change No action, --undo, or --label plus pattern and decision.
#' @return Validated bounded event history. Invalid state stops the operation.
corrections <- function(demo, patterns, change) {
  raw <- .Call("feedback_log", demo, NULL, NULL)
  stopifnot(is.raw(raw), !any(raw == as.raw(0)))
  history <- strsplit(rawToChar(raw), "\n", fixed = TRUE)[[1]]
  valid <- "^[0-4][1-4][0-4][01]{8}[ds]$"
  stopifnot(all(grepl(valid, history)), length(raw) == 13L * length(history))
  if (!length(change)) {
    return(history)
  }
  if (identical(change, "--undo")) {
    stopifnot(length(history) > 0L)
    history <- head(history, -1)
  } else {
    stopifnot(
      length(change) == 3L,
      change[1] == "--label",
      change[2] %in% patterns,
      change[3] %in% c("dummy", "sensitive"),
      length(history) < 256L
    )
    history <- c(history, paste0(change[2], substr(change[3], 1, 1)))
  }
  bytes <- if (length(history)) {
    charToRaw(paste0(history, "\n", collapse = ""))
  } else {
    raw()
  }
  stopifnot(identical(.Call("feedback_log", demo, raw, bytes), bytes))
  history
}

#' Prepare the attention queue and complete audit order.
#' @param scan Detector results including coverage.
#' @param tree Original ranking tree or NULL.
#' @param demo Select synthetic feedback.
#' @param feedback Explicit opt-in to correction history.
#' @param change Validated command suffix for labeling or undo.
#' @return Counts and sanitized, ordered finding locations.
queue_report <- function(scan, tree, demo, feedback, change) {
  stopifnot(
    !length(change) || (feedback && !scan$skipped),
    !feedback || !is.null(tree)
  )
  hits <- scan$hits
  data <- if (length(hits)) context_rows(hits)
  patterns <- if (length(hits)) do.call(paste0, data) else character()
  models <- if (length(hits) && !is.null(tree)) train_ladder()
  history <- if (feedback) corrections(demo, patterns, change) else character()
  items <- list()
  attention <- 0L
  if (length(hits)) {
    risk <- tiers(data, models, history)
    attention <- sum(risk$tier != "likely_dummy")
    groups <- match(risk$tier, c("sensitive", "uncertain", "likely_dummy"))
    order <- order(groups, order(review_order(hits, tree)))
    items <- lapply(seq_along(order), function(rank) {
      i <- order[rank]
      h <- hits[[i]]
      list(
        rank = rank,
        entry = h$file,
        alias = h$alias,
        line = h$line,
        category = h$category,
        tier = risk$tier[i],
        pattern = risk$pattern[i]
      )
    })
  }
  list(
    complete = scan$skipped == 0,
    skipped = scan$skipped,
    attention = attention,
    findings = length(hits),
    labels = length(history),
    items = items
  )
}

#' Print only fixed categories/counts unless a local location view is selected.
#' @param scan Original coverage counters.
#' @param queue Sanitized output of queue_report.
#' @param locations Include local alias, line and coarse patterns.
#' @param json Enable explicit JSON location view for the local UI.
#' @return Exit status, including 1 for an all-dummy finding set.
emit_queue <- function(scan, queue, locations, json) {
  if (json) {
    cat(jsonlite::toJSON(queue, auto_unbox = TRUE), "\n", sep = "")
  } else {
    cat(
      if (queue$complete) "COMPLETE" else "INCOMPLETE",
      "entries",
      scan$entries,
      "files",
      scan$files,
      "bytes",
      scan$bytes,
      "git_excluded",
      scan$excluded,
      "skipped",
      scan$skipped,
      "findings",
      queue$findings,
      "\n"
    )
    categories <- vapply(queue$items, function(item) item$category, "")
    for (category in c(
      "assignment",
      "context",
      "delimiter",
      names(structured)
    )) {
      cat(category, sum(categories == category), "\n")
    }
    cat("attention", queue$attention, "labels", queue$labels, "\n")
    risk <- vapply(queue$items, function(item) item$tier, "")
    for (tier in c("sensitive", "uncertain", "likely_dummy")) {
      cat(tier, sum(risk == tier), "\n")
    }
    if (locations) {
      for (item in queue$items) {
        cat(
          "entry",
          item$entry,
          "location",
          item$alias,
          "line",
          item$line,
          item$category,
          item$tier,
          item$pattern,
          "\n"
        )
      }
    }
  }
  if (!queue$complete) 2L else as.integer(queue$findings > 0L)
}
