#' Turn detector records into coarse rows for context learning.
#' @param hits Nonempty candidate list.
#' @return Numeric features with no location, family, literal or identity.
context_rows <- function(hits) {
  as.data.frame(do.call(rbind, lapply(hits, function(h) c(h$x, h$context))))
}

#' Generate three consecutive lessons with independent synthetic roots.
#' @return Coarse examples with curriculum stage and synthetic label.
lessons <- function() {
  set.seed(12091)
  random <- function(n) {
    paste(sample(c(letters, LETTERS, 0:9), n, TRUE), collapse = "")
  }
  rows <- list()
  for (i in seq_len(24)) {
    # Stage one teaches explicit substitutions and obvious synthetic markers.
    # Stage two adds weak literals and code context. Stage three intentionally
    # contradicts the shortcut that every value in a fixture is disposable.
    examples <- list(
      c("1", "dummy", "example", paste0("dummy-input-", i)),
      c("1", "dummy", "", paste0("${REF_", i, "}")),
      c("1", "sensitive", "prod", random(18)),
      c("1", "sensitive", "", random(31)),
      c("2", "dummy", "mock", paste0("mock-key-", i)),
      c("2", "dummy", "assert", paste0("sample-code-", random(4))),
      c("2", "sensitive", "live", random(9)),
      c("2", "sensitive", "", paste0("fake-", random(20))),
      c("3", "sensitive", "assert", random(32)),
      c("3", "sensitive", "fixture", paste0("glpat-", random(26))),
      c("3", "sensitive", "production", paste0("test-", random(22))),
      c("3", "dummy", "test_that", paste0("test-", random(8))),
      c("3", "dummy", "fixture", paste0("not-real-", i)),
      c("3", "dummy", "", paste0("$ENV_", i))
    )
    for (row in examples) {
      hit <- detect(paste(row[3], paste0("api_key=", row[4])))
      stopifnot(length(hit) == 1L)
      rows[[length(rows) + 1L]] <- list(
        stage = as.integer(row[1]),
        label = row[2],
        hit = hit[[1]]
      )
    }
  }
  data.frame(
    stage = vapply(rows, function(r) r$stage, integer(1)),
    label = factor(
      vapply(rows, function(r) r$label, ""),
      levels = c("dummy", "sensitive")
    ),
    context_rows(lapply(rows, function(r) r$hit))
  )
}

#' Train successively deeper cumulative context trees with rehearsal.
#' @param data Synthetic curriculum, excluding the independent challenges.
#' @return Three bounded trees. Earlier examples recur to reduce forgetting.
train_ladder <- function(data = lessons()) {
  lapply(1:3, function(stage) {
    rows <- data[data$stage <= stage, setdiff(names(data), "stage")]
    rpart::rpart(
      label ~ .,
      data = rows,
      method = "class",
      control = rpart::rpart.control(
        maxdepth = stage + 1L,
        minbucket = 5,
        cp = 0.005,
        xval = 0
      )
    )
  })
}

#' Classify risk while reserving protected shapes for human attention.
#' @param data Coarse rows.
#' @param models Optional cumulative trees.
#' @param history Validated correction events, one per local vote.
#' @return Coarse pattern codes, risk tiers and model estimates.
tiers <- function(data, models = NULL, history = character()) {
  pattern <- do.call(paste0, data)
  # A high-entropy literal or provider-shaped value may be pasted into a test.
  # Never let the model or a "dummy" vote remove it from the attention queue.
  protected <- data$structured == 1 |
    (data$reference == 0 &
      (data$production == 1 | (data$entropy >= 3 & data$width >= 2)))
  eligible <- !protected &
    (data$reference == 1 | data$fixture == 1 | data$synthetic == 1)
  obvious <- data$reference == 1 | (data$synthetic == 1 & data$fixture == 1)
  probability <- if (is.null(models)) {
    ifelse(obvious, 0, 0.5)
  } else {
    votes <- vapply(
      models,
      function(model) {
        as.numeric(predict(model, data, type = "prob")[, "sensitive"])
      },
      numeric(nrow(data))
    )
    as.numeric(matrix(votes, nrow = nrow(data)) %*% c(0.1, 0.3, 0.6))
  }
  tier <- rep("uncertain", nrow(data))
  tier[obvious & eligible & probability <= 0.3] <- "likely_dummy"
  tier[
    protected | (probability >= 0.8 & data$synthetic == 0 & data$fixture == 0)
  ] <- "sensitive"
  # A conflicting sensitive correction wins on the exact same coarse bucket.
  # This is bounded supervision over features, never a value allowlist.
  if (length(history)) {
    codes <- substring(history, 1, 11)
    labels <- substring(history, 12)
    # Smooth each bucket with one prior observation from the ensemble.
    # This online update shares evidence across different values and files,
    # without letting a large bucket move the boundaries of adjacent buckets.
    evidence <- function(label) {
      counts <- table(codes[labels == label])
      out <- as.numeric(counts[match(pattern, names(counts))])
      out[is.na(out)] <- 0
      out
    }
    negative <- evidence("d")
    positive <- evidence("s")
    probability <- (probability + positive) / (1 + negative + positive)
    tier[eligible & negative > 0 & probability <= 0.3] <- "likely_dummy"
    tier[positive > 0] <- "sensitive"
  }
  list(tier = tier, pattern = pattern, probability = probability)
}

#' Generate the interactive review sandbox without storing source examples.
#' @return Synthetic scan independent of the training fixtures.
review_demo <- function() {
  set.seed(52661)
  random <- function(n) {
    paste(sample(c(letters, LETTERS, 0:9), n, TRUE), collapse = "")
  }
  lines <- c(
    'assert password="dummy-value"',
    'token=${DEPLOY_TOKEN}',
    'mock api_key="local-unit-only"',
    paste0("fixture token=", random(36)),
    paste0("production password=", random(15)),
    "password=changeme",
    paste0("assert token=glpat-", random(21))
  )
  hits <- parse_bytes(charToRaw(paste(lines, collapse = "\n")), 1L, 100L)
  for (i in seq_along(hits)) {
    hits[[i]]$alias <- "."
  }
  list(
    entries = 1L,
    files = 1L,
    bytes = sum(nchar(lines)) + length(lines) - 1L,
    skipped = 0L,
    excluded = 0L,
    hits = hits
  )
}
