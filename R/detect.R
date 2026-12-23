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

# Set only while a baseline is written or compared. See R/baseline.R.
seal <- new.env(parent = emptyenv())
seal$salt <- ""

#' Shorten a salted digest until many inputs share each result.
#' @param use Separates the purposes a digest serves.
#' @param text Input that must not be recoverable from the result.
#' @param width Hexadecimal digits to keep.
#' @return Lowercase hexadecimal text.
digest_text <- function(use, text, width) {
  bytes <- charToRaw(paste(seal$salt, use, text, sep = "\n"))
  substr(tools::sha256sum(bytes = bytes), 1L, width)
}

#' Encode candidate-local cues before discarding the value.
#' @param value Candidate text, used only inside this call.
#' @param category Fixed detector family.
#' @param fixture Binary evidence of a test or example context.
#' @param production Binary evidence of an operational context.
#' @param issued Whether the key names something a machine normally generates.
#' @param quoted Whether the value starts right after a quotation mark.
#' @return Numeric features, fixed category and zero raw evidence.
candidate <- function(
  value,
  category,
  fixture,
  production,
  issued = FALSE,
  quoted = FALSE
) {
  strong <- category %in%
    c("provider", "jwt", "userinfo", "delimiter") ||
    any(vapply(structured, grepl, logical(1), x = value, perl = TRUE))
  flags <- c(
    fixture = fixture,
    production = production,
    reference = grepl(
      "^\\$([A-Za-z_][A-Za-z0-9_]*|\\{[A-Za-z_][A-Za-z0-9_]*\\})$",
      value
    ),
    synthetic = grepl(
      "^(dummy|fake|mock|not[-_]real|changeme|replace[-_]me)([-_0-9]|$)|^x{3,}$",
      value,
      ignore.case = TRUE
    ),
    structured = strong,
    issued = issued || strong,
    quoted = quoted,
    # Calls, templates and lookups are code that yields a value elsewhere.
    expression = grepl("[](){}<>$%[]", value),
    # Letters joined by separators: identifiers, paths, package names, prose.
    wordlike = grepl(
      "^[/._-]*[A-Za-z]{1,20}([./_-]+[A-Za-z]{1,20})*[/._-]*$",
      value
    )
  )
  list(
    category = category,
    check = if (nzchar(seal$salt)) digest_text("check", value, 2L),
    x = features(value, category),
    context = as.integer(flags) |> setNames(names(flags))
  )
}

#' Detect assignments, contextual tokens and private key boundaries.
#' @param line A single validated line of at most 4096 bytes.
#' @return List of coarse feature vectors with fixed detector categories.
#' @param fixture Coarse fixture flag, never a path.
#' @param production Coarse production flag.
detect <- function(line, fixture = FALSE, production = FALSE) {
  fixture <- fixture ||
    grepl(
      "(?i)\\b(assert|fixture|mock|synthetic|example|scanner_test|test_that|detect|scan|scan_line)\\b",
      line,
      perl = TRUE
    )
  production <- production ||
    grepl("(?i)\\b(prod|production|live|deploy)\\b", line, perl = TRUE)
  hits <- list()
  if (
    grepl(
      "-----(BEGIN|END) ([A-Z0-9 ]{0,32})PRIVATE KEY-----",
      line,
      perl = TRUE
    )
  ) {
    hits <- list(candidate("key", "delimiter", fixture, production))
  }
  # A person can pick any password, so a word such as "mock" inside one proves
  # little. A service issues tokens and API keys, so there the word is evidence.
  machine <- "(?i)token|api[_-]?key|private[_-]?key|access[_-]?key[_-]?id|client[_-]?secret"
  pattern <- "(?i)\\b[[:alnum:]_]*(?:token|secret|password|passwd|pwd|api[_-]?key|private[_-]?key|credential|access[_-]?key[_-]?id|client[_-]?secret)[\"']?\\s*[:=]\\s*[\"']?([^\"'[:space:],;]{1,4096})"
  # A non-overlapping match consumes the value once, so contextual detection
  # below only sees the remainder of the line.
  matches <- gregexpr(pattern, line, perl = TRUE)[[1]]
  if (matches[1] > 0) {
    start <- attr(matches, "capture.start")[, 1]
    end <- start + attr(matches, "capture.length")[, 1] - 1
    for (i in seq_along(start)) {
      name <- sub("[:=].*", "", substr(line, matches[i], start[i] - 1L))
      hits[[length(hits) + 1L]] <- candidate(
        substr(line, start[i], end[i]),
        "assignment",
        fixture,
        production,
        issued = grepl(machine, name, perl = TRUE),
        quoted = substr(line, start[i] - 1L, start[i] - 1L) %in% c("'", '"')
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
      hits[[length(hits) + 1L]] <- candidate(
        token,
        category,
        fixture,
        production
      )
    }
    regmatches(line, matches) <- " "
  }
  if (grepl(context_words, line, perl = TRUE)) {
    matches <- gregexpr("[a-zA-Z0-9+/_.=-]{12,}", line, perl = TRUE)
    tokens <- regmatches(line, matches)[[1]]
    before <- matches[[1]] - 1L
    for (i in seq_along(tokens)) {
      if (tolower(tokens[i]) == "authorization") {
        next
      }
      item <- candidate(
        tokens[i],
        "context",
        fixture,
        production,
        quoted = substr(line, before[i], before[i]) %in% c("'", '"')
      )
      if (item$x["entropy"] >= 2) {
        hits[[length(hits) + 1L]] <- item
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
