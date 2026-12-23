#' Build a deterministic 52,000-character synthetic document in memory.
#' @return Document and a separate answer key never passed to the ranker.
sandbox <- function() {
  set.seed(52000)
  alphabet <- c(letters, LETTERS, 0:9, "_", "-")
  word <- function(n, chars = alphabet) {
    paste(sample(chars, n, TRUE), collapse = "")
  }
  values <- vapply(rep(c(13, 17, 23, 26), 10), word, "")
  decoys <- c(
    replicate(90, word(40, c(letters[1:6], 0:9))),
    replicate(70, paste0("example-", word(18))),
    replicate(20, word(25))
  )
  forms <- c("service_token=%s", "password: '%s'", "Bearer %s", 'api_key="%s"')
  fields <- c(sprintf(forms, c(values, decoys)), rep("worker ready", 180))
  shuffle <- sample.int(400)
  lines <- sprintf(
    "queue %03d received by local scheduler | %-65s | running scheduled job",
    1:400,
    fields[shuffle]
  )
  text <- paste0(sprintf("%-129s\n", lines), collapse = "")
  stopifnot(nchar(text) == 52000L)
  list(text = text, planted = which(shuffle <= length(values)), values = values)
}

#' Verify discovery and whole-line filtering with independent ground truth.
#' @param tree Optional trained tree.
#' @param fixture Synthetic sandbox with answer key.
#' @return Counts only. Failure cannot print source or a planted marker.
challenge <- function(tree, fixture = sandbox()) {
  hits <- parse_bytes(charToRaw(fixture$text), 1L, 4096L)$hits
  ranking <- review_order(hits, tree)
  positions <- vapply(hits[head(ranking, 500)], function(h) h$line, integer(1))
  ranks <- match(fixture$planted, positions)
  reviews <- if (anyNA(ranks)) length(positions) else max(ranks)
  # Only the verifier knows the last true positive. Filter all reviewed lines,
  # including decoys. This does not expose a redacted copy of an operator file.
  lines <- strsplit(fixture$text, "\n", fixed = TRUE)[[1]]
  lines[positions] <- "[removed]"
  clean <- paste(lines, collapse = "\n")
  remaining <- sum(vapply(
    fixture$values,
    grepl,
    logical(1),
    x = clean,
    fixed = TRUE
  ))
  c(
    characters = nchar(fixture$text),
    passes = 1L,
    candidates = length(hits),
    reviewed = length(positions),
    last_required = reviews,
    planted = length(ranks),
    missed = sum(is.na(ranks)),
    remaining = remaining
  )
}
