#' Percent-encode a relative path without touching its separators.
#' @param path Relative path in UTF-8.
#' @return URI reference.
path_uri <- function(path) {
  parts <- strsplit(path, "/", fixed = TRUE)[[1]]
  paste(
    vapply(parts, utils::URLencode, "", reserved = TRUE, USE.NAMES = FALSE),
    collapse = "/"
  )
}

#' Print findings as SARIF 2.1.0 for code scanning tools.
#' File names and line numbers are included. Values never are.
#' @param scan Coverage counters.
#' @param queue Ordered findings from queue_report.
#' @return Invisible NULL.
write_sarif <- function(scan, queue) {
  text <- c(
    assignment = "Value assigned to a credential-like name",
    context = "Token-like text near an authentication word",
    delimiter = "Private key boundary",
    userinfo = "Password inside a URL",
    provider = "Token with a known provider prefix",
    jwt = "Text shaped like a JSON Web Token"
  )
  level <- c(sensitive = "error", uncertain = "warning", likely_dummy = "note")
  rules <- lapply(names(text), function(id) {
    list(
      id = id,
      shortDescription = list(text = text[[id]]),
      help = list(
        text = "Open the line, decide whether the value grants access, and revoke it if so."
      )
    )
  })
  results <- lapply(queue$items, function(item) {
    place <- list(
      artifactLocation = list(uri = path_uri(item$path)),
      region = list(startLine = item$line)
    )
    out <- list(
      ruleId = item$category,
      level = level[[item$tier]],
      message = list(
        text = sprintf(
          "%s. Review position %d of %d, %s. The value is not shown.",
          text[[item$category]],
          item$rank,
          queue$findings,
          sub("_", " ", item$tier)
        )
      ),
      locations = list(list(physicalLocation = place)),
      rank = round(100 * (1 - (item$rank - 1) / queue$findings), 2)
    )
    if (nzchar(item$commit)) {
      out$properties <- list(commit = item$commit)
    }
    out
  })
  run <- list(
    tool = list(
      driver = list(
        name = "secret-triage",
        informationUri = "https://github.com/Cow8egg/secret-triage",
        rules = rules
      )
    ),
    invocations = list(list(
      executionSuccessful = queue$complete,
      properties = list(skipped = queue$skipped, known = queue$known)
    )),
    columnKind = "unicodeCodePoints",
    results = results
  )
  report <- list(
    `$schema` = "https://json.schemastore.org/sarif-2.1.0.json",
    version = "2.1.0",
    runs = list(run)
  )
  cat(jsonlite::toJSON(report, auto_unbox = TRUE, digits = 4), "\n", sep = "")
  invisible(NULL)
}
