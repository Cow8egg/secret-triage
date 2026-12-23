# Options that stop a scanned repository from running programs, adding colour
# or context, renaming prefixes or fetching objects while Git prints a diff.
diff_options <- paste(
  "--no-ext-diff --no-textconv --no-color --no-renames --unified=0",
  "--inter-hunk-context=0 --submodule=short --src-prefix=a/ --dst-prefix=b/"
)

#' Scan the lines that Git records as added, without a working-tree read.
#' @param path Explicit relative directory of one Git checkout.
#' @param history TRUE for every reachable commit, FALSE for staged changes.
#' @param allow_binary Count binary changes instead of failing coverage.
#' @return Same structure as scan_path. Findings also carry path and commit.
scan_changes <- function(path, history, allow_binary = FALSE) {
  dyn.load("guard.so")
  # The guard refuses links, absolute paths and anything outside this folder.
  stopifnot(is.character(.Call("inspect_entry", path, file_limit, 16384L)))
  Sys.unsetenv(grep("^GIT_", names(Sys.getenv()), value = TRUE))
  Sys.setenv(
    GIT_CONFIG_NOSYSTEM = "1",
    GIT_CONFIG_GLOBAL = "/dev/null",
    GIT_NO_LAZY_FETCH = "1",
    GIT_OPTIONAL_LOCKS = "0",
    GIT_TERMINAL_PROMPT = "0",
    # Never climb from an ordinary folder into this tool's own repository.
    GIT_CEILING_DIRECTORIES = dirname(normalizePath(path))
  )
  git <- paste(
    "git --no-pager -C",
    shQuote(path),
    "-c safe.directory='*' -c core.fsmonitor=false -c core.hooksPath=/dev/null",
    "-c core.quotePath=false -c log.showRoot=true -c diff.orderFile=/dev/null"
  )
  action <- if (history) {
    paste(
      "log --all --full-history --no-show-signature --no-notes",
      "--format='commit %H' --patch"
    )
  } else {
    "diff --cached"
  }
  con <- pipe(paste(git, action, diff_options, "2>/dev/null"), "rb")
  on.exit(if (!is.null(con)) close(con))
  state <- new_diff()
  repeat {
    lines <- readLines(con, 50000L, warn = FALSE, skipNul = TRUE)
    if (!length(lines)) {
      break
    }
    read_diff(state, lines, path)
    if (state$full) break
  }
  status <- close(con)
  con <- NULL
  # A null status is success. Stopping early at a limit is already counted.
  failed <- !is.null(status) && status != 0L
  binary <- state$binary
  list(
    hits = unlist(state$batches, recursive = FALSE),
    skipped = state$unread +
      state$full +
      (failed && !state$full) +
      if (allow_binary) 0L else binary,
    entries = state$files,
    files = state$files,
    excluded = 0L,
    binary = if (allow_binary) binary else 0L,
    bytes = state$bytes
  )
}

#' Create the running state of one diff.
#' @return Mutable counters and position.
new_diff <- function() {
  state <- new.env(parent = emptyenv())
  state$removed <- state$added <- state$number <- 0L
  state$files <- state$binary <- state$unread <- state$count <- 0L
  state$bytes <- 0
  state$full <- FALSE
  state$commit <- state$path <- ""
  state$batches <- list()
  state
}

#' Consume one chunk of diff output. Hunk sizes, not prefixes, delimit content,
#' so an added line that imitates a diff header stays content.
#' @param state Result of new_diff.
#' @param lines Raw output lines. A hunk may continue in the next chunk.
#' @param root Selected directory, used only for test or production context.
#' @return Invisible NULL. The state is updated.
read_diff <- function(state, lines, root) {
  state$bytes <- state$bytes + sum(nchar(lines, type = "bytes") + 1)
  at <- 1L
  parts <- list()
  while (at <= length(lines)) {
    open <- state$removed + state$added
    if (open > 0L) {
      block <- lines[at:min(length(lines), at + open - 1L)]
      at <- at + length(block)
      mark <- substr(block, 1L, 1L)
      plus <- mark == "+"
      state$removed <- state$removed - sum(mark == "-")
      state$added <- state$added - sum(plus)
      if (any(plus)) {
        numbers <- state$number + seq_len(sum(plus)) - 1L
        state$number <- state$number + sum(plus)
        parts[[length(parts) + 1L]] <- list(
          text = substring(block[plus], 2L),
          number = numbers,
          path = state$path,
          commit = state$commit,
          file = state$files
        )
      }
      next
    }
    line <- lines[at]
    at <- at + 1L
    if (startsWith(line, "@@ ")) {
      hunk <- regmatches(
        line,
        regexec("^@@ -[0-9]+(,([0-9]+))? [+]([0-9]+)(,([0-9]+))? @@", line)
      )[[1]]
      stopifnot(length(hunk) == 6L)
      size <- function(text) if (nzchar(text)) as.integer(text) else 1L
      state$removed <- size(hunk[3])
      state$number <- as.integer(hunk[4])
      state$added <- size(hunk[6])
    } else if (startsWith(line, "+++ ")) {
      name <- sub("\t$", "", substring(line, 5L))
      name <- gsub('^"|"$', "", name)
      state$path <- sub("^b/", "", name)
      state$files <- state$files + 1L
    } else if (startsWith(line, "commit ")) {
      state$commit <- substr(line, 8L, 19L)
    } else if (startsWith(line, "Binary files ")) {
      state$binary <- state$binary + 1L
    }
  }
  if (length(parts)) {
    sizes <- lengths(lapply(parts, `[[`, "text"))
    each <- function(field) rep(vapply(parts, `[[`, "", field), sizes)
    path <- each("path")
    context <- file.path(root, path)
    found <- parse_lines(
      unlist(lapply(parts, `[[`, "text")),
      rep(vapply(parts, `[[`, integer(1), "file"), sizes),
      50000L - state$count,
      grepl(fixture_path, context, ignore.case = TRUE),
      grepl(production_path, context, ignore.case = TRUE),
      unlist(lapply(parts, `[[`, "number")),
      list(path = path, commit = each("commit"))
    )
    if (is.null(found)) {
      state$full <- TRUE
      return(invisible(NULL))
    }
    state$unread <- state$unread + found$unread
    for (i in seq_along(found$hits)) {
      found$hits[[i]]$alias <- paste0("./", found$hits[[i]]$file)
    }
    state$batches[[length(state$batches) + 1L]] <- found$hits
    state$count <- state$count + length(found$hits)
  }
  state$full <- state$full || state$bytes > 1073741824
  invisible(NULL)
}
