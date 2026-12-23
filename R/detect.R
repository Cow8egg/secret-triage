context_words <- "(?i)\\b(bearer|basic|authorization|auth|access|login|signature|token|key)\\b"
structured <- list(
  userinfo = "(?i)[a-z]{2,12}://[^/:@\\s]{1,128}:[^@\\s]{1,256}@",
  provider = "(?:gh[pousr]_|github_pat_|glpat-|xox[baprs]-|AKIA|ASIA)[A-Za-z0-9_-]{16,255}",
  jwt = "eyJ[A-Za-z0-9_-]{6,512}\\.[A-Za-z0-9_-]{6,1024}\\.[A-Za-z0-9_-]{8,512}"
)
# A cheap vector filter lets large source files skip the per-line R loop.
prefilter <- paste(
  c(
    context_words,
    "://|gh[pousr]_|github_pat_|glpat-|xox[baprs]-|AKIA|ASIA|eyJ",
    "(?i)private key|token|secret|password|passwd|pwd|key|credential"
  ),
  collapse = "|"
)

#' Reduce a single token to ordered bands and binary flags.
#' @param value Candidate text, retained only during feature extraction.
#' @param context One of the three detector categories.
#' @return Numeric features only, suitable for fitting and prediction.
features <- function(value, context) {
  chars <- strsplit(value, "", fixed = TRUE)[[1]]
  p <- as.numeric(table(chars)) / length(chars)
  classes <- c("[a-z]", "[A-Z]", "[0-9]", "[^a-zA-Z0-9]")
  c(
    width = findInterval(nchar(value), c(12, 20, 32, 48)),
    variety = sum(vapply(classes, grepl, logical(1), x = value)),
    entropy = findInterval(-sum(p * log2(p)), c(2, 3, 4, 5)),
    placeholder = as.integer(grepl(
      "dummy|example|sample|changeme|test|^x+$",
      value,
      ignore.case = TRUE
    )),
    assignment = as.integer(context == "assignment"),
    key = as.integer(context == "delimiter")
  )
}

#' Detect assignments, contextual tokens and private key boundaries.
#' @param line A single validated line of at most 4096 bytes.
#' @return List of coarse feature vectors with fixed detector categories.
detect <- function(line) {
  hits <- list()
  if (
    grepl(
      "-----(BEGIN|END) ([A-Z0-9 ]{0,32})PRIVATE KEY-----",
      line,
      perl = TRUE
    )
  ) {
    hits <- list(list(category = "delimiter", x = features("key", "delimiter")))
  }
  pattern <- "(?i)\\b[[:alnum:]_]*(?:token|secret|password|passwd|pwd|api[_-]?key|private[_-]?key|credential|access[_-]?key[_-]?id|client[_-]?secret)[\"']?\\s*[:=]\\s*[\"']?([^\"'[:space:],;]{1,4096})"
  # A non-overlapping match consumes the value once, so contextual detection
  # below only sees the remainder of the line.
  matches <- gregexpr(pattern, line, perl = TRUE)[[1]]
  if (matches[1] > 0) {
    start <- attr(matches, "capture.start")[, 1]
    end <- start + attr(matches, "capture.length")[, 1] - 1
    for (i in seq_along(start)) {
      hits[[length(hits) + 1L]] <- list(
        category = "assignment",
        x = features(substr(line, start[i], end[i]), "assignment")
      )
    }
    regmatches(line, list(matches)) <- " "
  }
  # URI userinfo, structured provider tokens and JWT-shaped segments.
  for (category in names(structured)) {
    matches <- gregexpr(structured[[category]], line, perl = TRUE)
    if (matches[[1]][1] < 0) {
      next
    }
    for (token in regmatches(line, matches)[[1]]) {
      hits[[length(hits) + 1L]] <- list(
        category = category,
        x = features(token, category)
      )
    }
    regmatches(line, matches) <- " "
  }
  if (grepl(context_words, line, perl = TRUE)) {
    for (token in regmatches(
      line,
      gregexpr("[a-zA-Z0-9+/_.=-]{12,}", line, perl = TRUE)
    )[[1]]) {
      if (tolower(token) == "authorization") {
        next
      }
      x <- features(token, "context")
      if (x["entropy"] >= 2) {
        hits[[length(hits) + 1L]] <- list(category = "context", x = x)
      }
    }
  }
  hits
}

#' Calculate the deterministic rule baseline.
#' @param x Data frame of coarse candidate features.
#' @return Priority per candidate. Higher values are reviewed first.
baseline <- function(x) {
  10 * x$key + 2 * x$assignment + x$entropy + x$width - 5 * x$placeholder
}
