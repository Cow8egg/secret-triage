#' Generate a single split directly from its own template families.
#' @param split One of train, validation, final. No variant crosses a split.
#' @return Labels, split metadata and numeric features. Misses have NA features.
examples <- function(split) {
  index <- match(split, c("train", "validation", "final"))
  set.seed(8250 + index)
  random <- function(n, alphabet = c(letters, LETTERS, 0:9, "-", "_")) {
    paste(sample(alphabet, n, replace = TRUE), collapse = "")
  }
  template <- c("export APP_TOKEN=%s", "password: '%s'", '"api-key": "%s"')[
    index
  ]
  header <- c("Bearer %s", "Authorization: %s", "login %s")[index]
  unmarked <- c("memo %s", "setting %s", "data %s")[index]
  rows <- vector("list", 15L)
  for (group in 1:15) {
    hex <- c(letters[1:6], 0:9)
    # Pairs share a root, so grouping only by row would leak near duplicates.
    root <- random(21 + index)
    values <- c(
      root,
      paste0(root, "1"),
      random(16),
      random(9, letters),
      random(if (group %% 3 == 0) 48 else 28),
      random(64, hex),
      random(40, hex),
      paste0("sample-", random(15)),
      paste(
        vapply(c(8, 4, 4, 4, 12), random, "", alphabet = hex),
        collapse = "-"
      ),
      paste0("dummy", random(24)),
      random(if (group %% 2 == 0) 16 else 24),
      paste0("test", random(18)),
      random(16)
    )
    forms <- c(
      rep(template, 4),
      header,
      template,
      header,
      rep(template, 3),
      header,
      template,
      unmarked
    )
    batch <- lapply(seq_along(values), function(i) {
      hits <- detect(sprintf(forms[i], values[i]))
      stopifnot(length(hits) <= 1L)
      if (length(hits)) {
        hits[[1]]$x
      } else {
        features("none", "context") * NA_real_
      }
    })
    features_by_row <- do.call(rbind, batch)
    rows[[group]] <- data.frame(
      family = forms,
      group = paste(index, group),
      found = !is.na(features_by_row[, "width"]),
      label = ifelse(seq_along(values) %in% c(1:5, 13), "review", "other"),
      features_by_row
    )
  }
  data <- do.call(rbind, rows)
  data$label <- factor(data$label, levels = c("other", "review"))
  data[sample.int(nrow(data)), ]
}

predictors <- c(
  "width",
  "variety",
  "entropy",
  "placeholder",
  "assignment",
  "key"
)

#' Fit and prune a bounded tree using synthetic candidates only.
#' @param train Generated training split.
#' @param validation Separate split for choosing pruning complexity.
#' @return One tree shared by scoring, rule extraction and evaluation.
train_tree <- function(
  train = examples("train"),
  validation = examples("validation")
) {
  stopifnot(
    packageVersion("rpart") == "4.1.27",
    packageVersion("rattle") == "5.6.2"
  )
  data <- train[train$found, c("label", predictors)]
  valid <- validation[validation$found, ]
  full <- rpart::rpart(
    label ~ .,
    data,
    method = "class",
    control = rpart::rpart.control(
      maxdepth = 4,
      minbucket = 6,
      cp = 0,
      xval = 0
    )
  )
  trees <- lapply(c(0.08, 0.04, 0.02, 0.01), function(cp) {
    rpart::prune(full, cp = cp)
  })
  losses <- vapply(
    trees,
    function(tree) {
      mean((score(tree, valid) - (valid$label == "review"))^2)
    },
    numeric(1)
  )
  trees[[which.min(losses)]]
}

#' Rank candidates without applying a rejection threshold.
#' @param tree Validated in-process rpart object.
#' @param data Candidate feature table.
#' @return Review probability for every row.
score <- function(tree, data) {
  predict(tree, data[, predictors, drop = FALSE], type = "prob")[, "review"]
}

#' Produce reproducible Rattle evidence for the final candidate set.
#' @param tree Fitted training tree.
#' @param final Independent final examples including detector misses.
#' @return Rule text, confusion counts and number of positives in each top 20.
evaluate <- function(tree, final = examples("final")) {
  data <- final[final$found, ]
  predicted <- predict(tree, data[, predictors], type = "class")
  matrix <- rattle::errorMatrix(data$label, predicted, count = TRUE)
  stopifnot(all(matrix[, 1:2] == table(data$label, predicted)))
  rules <- capture.output(rattle::asRules(tree))
  top <- function(priority) {
    index <- order(-priority, seq_along(priority))
    sum(data$label[index[1:20]] == "review")
  }
  list(
    rules = trimws(rules, which = "right"),
    confusion = matrix,
    baseline = top(baseline(data)),
    model = top(score(tree, data))
  )
}
