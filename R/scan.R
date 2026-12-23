#' Parse a capped UTF-8 byte stream and immediately discard source text.
#' @param bytes Raw content of one regular file.
#' @param file Integer ordinal, never a path string.
#' @param limit Remaining finding capacity.
#' @return List of feature records, or NULL for rejected input.
parse_bytes <- function(bytes, file, limit) {
  if (any(bytes == as.raw(0))) {
    return(NULL)
  }
  text <- rawToChar(bytes)
  if (!validUTF8(text)) {
    return(NULL)
  }
  Encoding(text) <- "UTF-8"
  lines <- strsplit(text, "\n", fixed = TRUE)[[1]]
  if (any(nchar(lines, type = "bytes") > 4096L)) {
    return(NULL)
  }
  hits <- list()
  for (i in grep(prefilter, lines, perl = TRUE)) {
    for (hit in detect(lines[i])) {
      if (length(hits) >= limit) {
        return(NULL)
      }
      hits[[length(hits) + 1L]] <- c(hit, list(file = file, line = i))
    }
  }
  hits
}

#' Scan a relative path under the current checkout without following links.
#' @param path Explicit file or directory relative to this workspace.
#' @return Findings and coverage. Any failure marks the result incomplete.
#' @param repo Exclude Git administrative data from the working-tree scope.
scan_path <- function(path, repo = FALSE) {
  if (.Platform$OS.type != "unix") {
    stop("unsupported platform")
  }
  dyn.load("guard.so")
  # Depth-first traversal bounds the live path stack. Results retain ordinals,
  # never source paths or content. Stop scheduling work on resource exhaustion.
  state <- new.env(parent = emptyenv())
  state$entries <- state$skipped <- state$files <- state$excluded <- state$count <- 0L
  state$budget <- 1073741824L
  state$batches <- list()
  visit <- function(entry, depth, alias) {
    state$entries <- state$entries + 1L
    if (depth > 64L || state$entries > 100000L) {
      state$skipped <- state$skipped + 1L
      return(invisible(NULL))
    }
    data <- tryCatch(
      .Call("inspect_entry", entry, min(state$budget, 1048576L), 16384L),
      error = function(e) NULL
    )
    if (is.character(data)) {
      Encoding(data) <- "UTF-8"
      invalid <- !validUTF8(data)
      state$skipped <- state$skipped + sum(invalid)
      data <- data[!invalid]
      if (repo) {
        state$excluded <- state$excluded + sum(data == ".git")
        data <- data[data != ".git"]
      }
      children <- sort(data, method = "radix")
      for (i in seq_along(children)) {
        if (
          state$entries >= 100000L ||
            state$budget <= 0L ||
            state$count >= 50000L
        ) {
          state$skipped <- state$skipped + 1L
          break
        }
        visit(
          paste0(entry, "/", children[i]),
          depth + 1L,
          paste0(alias, "/", i)
        )
      }
      return(invisible(NULL))
    }
    found <- NULL
    if (is.raw(data)) {
      state$budget <- state$budget - length(data)
      found <- tryCatch(
        parse_bytes(data, state$entries, 50000L - state$count),
        error = function(e) NULL
      )
    }
    if (is.null(found)) {
      state$skipped <- state$skipped + 1L
    } else {
      state$files <- state$files + 1L
      if (length(found)) {
        for (i in seq_along(found)) {
          found[[i]]$alias <- alias
        }
        state$batches[[length(state$batches) + 1L]] <- found
        state$count <- state$count + length(found)
      }
    }
    invisible(NULL)
  }
  visit(path, 0L, ".")
  list(
    hits = unlist(state$batches, recursive = FALSE),
    skipped = state$skipped,
    entries = state$entries,
    files = state$files,
    excluded = state$excluded,
    bytes = 1073741824L - state$budget
  )
}

#' Assign a stable review order without dropping low scores.
#' @param hits Complete list of detector results.
#' @param tree In-process tree or NULL for deterministic rules.
#' @return Ordered original indices. No generated text is executed.
review_order <- function(hits, tree) {
  if (!length(hits)) {
    return(integer())
  }
  data <- as.data.frame(do.call(rbind, lapply(hits, function(h) h$x)))
  priority <- if (is.null(tree)) baseline(data) else score(tree, data)
  stopifnot(length(priority) == length(hits), all(is.finite(priority)))
  order(-priority, seq_along(priority))
}

#' Emit fixed categories and counts. Optional ordinals are local-only.
#' @param scan Coverage and findings from scan_path.
#' @param tree Optional fitted tree.
#' @param locations Print ranked file ordinals and line numbers.
#' @return Exit status, with incomplete coverage taking precedence.
report <- function(scan, tree, locations) {
  hits <- scan$hits
  index <- review_order(hits, tree)
  cat(
    if (scan$skipped) "INCOMPLETE" else "COMPLETE",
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
    length(hits),
    "\n"
  )
  categories <- vapply(hits, function(h) h$category, "")
  for (category in c("assignment", "context", "delimiter", names(structured))) {
    cat(category, sum(categories == category), "\n")
  }
  if (locations) {
    for (i in index) {
      cat(
        "entry",
        hits[[i]]$file,
        "location",
        hits[[i]]$alias,
        "line",
        hits[[i]]$line,
        hits[[i]]$category,
        "\n"
      )
    }
  }
  if (scan$skipped) 2L else as.integer(length(hits) > 0L)
}
