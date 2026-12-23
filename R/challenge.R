#' Evaluate the context ladder on previously unseen source templates.
#' @return Numeric features and separate synthetic truth for every candidate.
adversarial <- function() {
  set.seed(69339)
  random <- function(n) {
    paste(sample(c(letters, LETTERS, 0:9), n, TRUE), collapse = "")
  }
  hits <- list()
  for (i in 1:20) {
    # Deliberately include a weak working password and a random dummy. No
    # lexical method can identify every value's actual validity.
    lines <- c(
      paste0('detect("service_token=fake-local-', i, '")'),
      paste0('credential: "${BUILD_REF_', i, '}"'),
      paste0('scanner_test password=sample-', i),
      paste0('access_token: "unit-label-', i, '"'),
      paste0('fixture secret=', random(28)),
      paste0('client_secret: "', random(31), '"'),
      paste0('detect("service_token=github_pat_', random(36), '")'),
      paste0('deploy credential=test-', random(8)),
      paste0('scanner_test password=', random(25)),
      paste0('fixture token=sample-', i)
    )
    for (line in lines) {
      row <- detect(line)
      stopifnot(length(row) == 1L)
      hits[[length(hits) + 1L]] <- row[[1]]
    }
  }
  data.frame(
    actual = rep(rep(c("dummy", "sensitive"), each = 5), 20),
    context_rows(hits)
  )
}

#' Report independent per-stage errors and final guarded queue counts.
#' @return Exit status zero only when all independent counts agree.
curriculum <- function() {
  models <- train_ladder()
  challenge <- adversarial()
  x <- challenge[setdiff(names(challenge), "actual")]
  truth <- factor(challenge$actual, levels = c("dummy", "sensitive"))
  for (i in seq_along(models)) {
    tree <- models[[i]]
    predicted <- predict(tree, x, type = "class")
    counts <- rattle::errorMatrix(truth, predicted, count = TRUE)
    stopifnot(all(counts[, 1:2] == table(truth, predicted)))
    cat(
      "stage",
      i,
      "trained",
      tree$frame$n[1],
      "sensitive called dummy",
      counts[2, 1],
      "dummy called sensitive",
      counts[1, 2],
      "\n"
    )
  }
  liberal <- x
  liberal$synthetic <- as.integer(x$synthetic == 1 | x$placeholder == 1)
  cat("Broad placeholder policy on development stress cases\n")
  print(table(truth, tiers(liberal, models)$tier))
  cat("Current policy on development stress cases\n")
  risk <- tiers(x, models)
  print(table(truth, risk$tier))
  cat("attention", sum(risk$tier != "likely_dummy"), "audit", nrow(x), "\n")
  held <- transfer_cases()
  cat("Separate transfer cases\n")
  print(table(held$actual, tiers(held[-1], models)$tier))
  0L
}

#' Frozen second audit with alternate assignment and code formats.
#' @return A separate held-out table including intentionally deceptive markers.
transfer_cases <- function() {
  set.seed(75403)
  random <- function(n) {
    paste(sample(c(letters, LETTERS, 0:9), n, TRUE), collapse = "")
  }
  hits <- list()
  for (i in 1:15) {
    lines <- c(
      paste0('scan_line("private_key=not-real-', i, '")'),
      paste0('client_secret=$VAULT_', i),
      paste0('mock passwd=test-', random(9)),
      paste0('assert passwd=mock-', i),
      paste0('assert passwd=sample-', i),
      paste0('private_key=', random(27)),
      paste0('scan_line("client_secret=fake-', random(25), '")'),
      paste0('live passwd=dummy-', i)
    )
    for (line in lines) {
      row <- detect(line)
      stopifnot(length(row) == 1L)
      hits[[length(hits) + 1L]] <- row[[1]]
    }
  }
  data.frame(
    actual = rep(c(rep("dummy", 3), rep("sensitive", 5)), 15),
    context_rows(hits)
  )
}
