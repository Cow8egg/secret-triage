#' Read or atomically append/undo an explicit reviewer correction.
#' @param demo Use the isolated synthetic log.
#' @param patterns Pattern codes actually present in this complete scan.
#' @param change No action, --undo, or --label plus pattern and decision.
#' @param preview Return the history a change would give without writing it.
#' @return Validated bounded event history. Invalid state stops the operation.
corrections <- function(demo, patterns, change, preview = FALSE) {
  raw <- .Call("feedback_log", demo, NULL, NULL)
  stopifnot(is.raw(raw), !any(raw == as.raw(0)))
  history <- strsplit(rawToChar(raw), "\n", fixed = TRUE)[[1]]
  valid <- "^[0-4][1-4][0-4][01]{12}[ds]$"
  stopifnot(all(grepl(valid, history)), length(raw) == 17L * length(history))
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
  if (preview) {
    return(history)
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
#' @param tree Ordering tree from train_field, or NULL for rules.
#' @param demo Select synthetic feedback.
#' @param feedback Explicit opt-in to correction history.
#' @param change Validated command suffix for labeling or undo.
#' @param preview Report what a change would move without saving it.
#' @param named Add file names. A baseline needs them but may not show them.
#' @return Counts and sanitized, ordered finding locations.
queue_report <- function(
  scan,
  tree,
  demo,
  feedback,
  change,
  preview = FALSE,
  named = FALSE
) {
  stopifnot(
    !length(change) || (feedback && !scan$skipped),
    !preview || length(change) == 3L,
    !feedback || !is.null(tree)
  )
  hits <- scan$hits
  data <- if (length(hits)) context_rows(hits)
  patterns <- if (length(hits)) do.call(paste0, data) else character()
  models <- if (length(hits) && !is.null(tree)) train_ladder()
  effect <- NULL
  if (preview) {
    now <- tiers(data, models, corrections(demo, patterns, character()))
    then <- tiers(data, models, corrections(demo, patterns, change, TRUE))
    group <- which(patterns == change[2])
    effect <- list(
      similar = length(group),
      moves = sum(now$tier != then$tier),
      from = now$tier[group[1]],
      to = then$tier[group[1]],
      # More dummy votes needed after this one. NA becomes "never".
      needed = if (is.na(then$needed[group[1]])) -1 else then$needed[group[1]]
    )
    change <- character()
  }
  history <- if (feedback) corrections(demo, patterns, change) else character()
  items <- list()
  attention <- 0L
  if (length(hits)) {
    risk <- tiers(data, models, history)
    attention <- sum(risk$tier != "likely_dummy")
    groups <- match(risk$tier, c("sensitive", "uncertain", "likely_dummy"))
    value <- if (is.null(tree)) baseline(data) else field_score(tree, data)
    order <- order(groups, -value, seq_along(value))
    items <- lapply(seq_along(order), function(rank) {
      i <- order[rank]
      h <- hits[[i]]
      out <- list(
        rank = rank,
        entry = h$file,
        alias = h$alias,
        line = h$line,
        category = h$category,
        tier = risk$tier[i],
        pattern = risk$pattern[i]
      )
      if (named) {
        out$path <- h$path
        out$commit <- h$commit
      }
      out
    })
  }
  out <- list(
    complete = scan$skipped == 0,
    skipped = scan$skipped,
    attention = attention,
    findings = length(hits),
    known = if (is.null(scan$known)) 0L else scan$known,
    labels = length(history),
    items = items
  )
  if (preview) {
    out$preview <- effect
  }
  out
}

#' Print only fixed categories and counts unless a location view is selected.
#' @param scan Original coverage counters.
#' @param queue Sanitized output of queue_report.
#' @param view One of counts, locations, paths, json or sarif.
#' @return Exit status, including 1 for an all-dummy finding set.
emit_queue <- function(scan, queue, view) {
  if (view == "json") {
    cat(jsonlite::toJSON(queue, auto_unbox = TRUE), "\n", sep = "")
  } else if (view == "sarif") {
    write_sarif(scan, queue)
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
    if (scan$binary) {
      cat("binary_not_scanned", scan$binary, "\n")
    }
    if (!is.null(scan$known)) {
      cat("known_in_baseline", scan$known, "\n")
    }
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
    if (!is.null(queue$preview)) {
      effect <- queue$preview
      cat(
        "preview similar",
        effect$similar,
        "moves",
        effect$moves,
        "from",
        effect$from,
        "to",
        effect$to,
        "further_votes_needed",
        if (effect$needed < 0) "never" else effect$needed,
        "\nnothing saved\n"
      )
    }
    for (item in queue$items) {
      if (view == "locations") {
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
      } else if (view == "paths") {
        # A hostile file name must not control the terminal.
        name <- gsub("[[:cntrl:]]", "?", item$path)
        place <- paste0(name, ":", item$line)
        if (nzchar(item$commit)) {
          place <- paste(item$commit, place)
        }
        cat(sprintf(
          "%4d  %-12s  %-10s  %s\n",
          item$rank,
          item$tier,
          item$category,
          place
        ))
      }
    }
  }
  if (!queue$complete) 2L else as.integer(queue$findings > 0L)
}
