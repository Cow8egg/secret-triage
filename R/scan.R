file_limit <- 4194304L
fixture_path <- "(^|[./_-])(tests?|specs?|fixtures?|examples?|samples?|mocks?)([./_-]|$)"
production_path <- "(^|[./_-])(prod|production|live|deploy)([./_-]|$)"

#' Detect candidates in decoded lines and discard the text.
#' @param lines Character vector, possibly containing unusable lines.
#' @param file Integer ordinal, one for all lines or one per line.
#' @param limit Remaining finding capacity.
#' @param fixture Whether the entry is in a test or example context.
#' @param production Whether the entry is in an operational context.
#' @param numbers Line number to report for each element.
#' @param source Paths and commits per line, only for reports that name files.
#' @return Feature records plus the number of lines that could not be read, or
#'   NULL when the finding capacity is exhausted.
parse_lines <- function(
  lines,
  file,
  limit,
  fixture = FALSE,
  production = FALSE,
  numbers = seq_along(lines),
  source = NULL
) {
  size <- length(lines)
  file <- rep_len(file, size)
  fixture <- rep_len(fixture, size)
  production <- rep_len(production, size)
  usable <- validUTF8(lines) & nchar(lines, type = "bytes") <= 4096L
  unread <- sum(!usable)
  lines[!usable] <- ""
  Encoding(lines) <- "UTF-8"
  hits <- list()
  for (i in grep(prefilter, lines, perl = TRUE)) {
    for (hit in detect(lines[i], fixture[i], production[i])) {
      if (length(hits) >= limit) {
        return(NULL)
      }
      if (hit$category == "delimiter" && nzchar(seal$salt)) {
        # Every key block opens with the same line. Its body tells them apart.
        body <- paste(lines[seq_len(size) %in% (i + 1:3)], collapse = "\n")
        hit$check <- digest_text("check", body, 2L)
      }
      hits[[length(hits) + 1L]] <- c(
        hit,
        list(file = file[i], line = numbers[i]),
        lapply(source, `[[`, i)
      )
    }
  }
  list(hits = hits, unread = unread)
}

#' Parse a capped UTF-8 byte stream and immediately discard source text.
#' @param bytes Raw content of one regular file.
#' @param ... Remaining arguments of parse_lines.
#' @return Result of parse_lines, or NULL for binary input.
parse_bytes <- function(bytes, ...) {
  if (any(bytes == as.raw(0))) {
    return(NULL)
  }
  text <- rawToChar(bytes)
  lines <- strsplit(text, "\n", fixed = TRUE, useBytes = TRUE)[[1]]
  parse_lines(lines, ...)
}

#' Scan a relative path under the current checkout without following links.
#' @param path Explicit file or directory relative to this workspace.
#' @return Findings and coverage. Any failure marks the result incomplete.
#' @param repo Exclude Git administrative data from the working-tree scope.
#' @param names Attach relative file names, for reports that need them.
#' @param allow_binary Count binary files instead of failing coverage.
scan_path <- function(
  path,
  repo = FALSE,
  names = FALSE,
  allow_binary = FALSE
) {
  if (.Platform$OS.type != "unix") {
    stop("unsupported platform")
  }
  dyn.load("guard.so")
  # Depth-first traversal bounds the live path stack. Results retain ordinals,
  # never source paths or content. Stop scheduling work on resource exhaustion.
  state <- new.env(parent = emptyenv())
  state$entries <- state$skipped <- state$files <- state$excluded <- state$count <- 0L
  state$binary <- 0L
  state$budget <- 1073741824L
  state$batches <- list()
  visit <- function(entry, depth, alias) {
    state$entries <- state$entries + 1L
    if (depth > 64L || state$entries > 100000L) {
      state$skipped <- state$skipped + 1L
      return(invisible(NULL))
    }
    data <- tryCatch(
      .Call("inspect_entry", entry, min(state$budget, file_limit), 16384L),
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
    if (allow_binary && is.raw(data) && any(data == as.raw(0))) {
      state$budget <- state$budget - length(data)
      state$binary <- state$binary + 1L
      return(invisible(NULL))
    }
    if (is.raw(data)) {
      state$budget <- state$budget - length(data)
      found <- tryCatch(
        parse_bytes(
          data,
          state$entries,
          50000L - state$count,
          grepl(fixture_path, entry, ignore.case = TRUE),
          grepl(production_path, entry, ignore.case = TRUE)
        ),
        error = function(e) NULL
      )
    }
    if (is.null(found)) {
      state$skipped <- state$skipped + 1L
    } else {
      # Keep what the readable lines show, but never call the file complete.
      if (found$unread) {
        state$skipped <- state$skipped + 1L
      } else {
        state$files <- state$files + 1L
      }
      found <- found$hits
      if (length(found)) {
        for (i in seq_along(found)) {
          found[[i]]$alias <- alias
          if (names) {
            found[[i]]$path <- if (depth) {
              substring(entry, nchar(path) + 2L)
            } else {
              basename(entry)
            }
            found[[i]]$commit <- ""
          }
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
    binary = state$binary,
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
