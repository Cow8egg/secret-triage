#' Combine labelled places into one weighted row per coarse pattern.
#' @param places Rows written by evaluation/extract.R.
#' @return Pattern with real and other weight. Large projects count less.
field_table <- function(places) {
  places <- places[nzchar(places$patterns), ]
  codes <- strsplit(places$patterns, "+", fixed = TRUE)
  row <- rep(seq_along(codes), lengths(codes))
  real <- places$label[row] == "T"
  # A project with 5,000 labels should not outvote fifty projects with ten.
  group <- paste(places$project[row], real)
  total <- tapply(places$n[row], group, sum)[group]
  weight <- as.numeric(places$n[row] / sqrt(total))
  out <- aggregate(
    data.frame(real = weight * real, other = weight * !real),
    list(pattern = unlist(codes)),
    sum
  )
  out$real <- round(out$real, 3)
  out$other <- round(out$other, 3)
  out[order(out$pattern), ]
}

#' Fit the ordering tree on hand-labelled open source projects.
#' @param table Weighted patterns, by default the checked-in training table.
#' @return One rpart tree of at most eight questions per finding.
train_field <- function(
  table = read.csv("R/field.csv", colClasses = c(pattern = "character"))
) {
  fields <- pattern_rows(table$pattern)
  rows <- rbind(fields, fields)
  rows$label <- factor(
    rep(c("real", "other"), each = nrow(fields)),
    levels = c("other", "real")
  )
  weight <- c(table$real, table$other)
  keep <- weight > 0
  rpart::rpart(
    label ~ .,
    data = rows[keep, ],
    weights = weight[keep],
    method = "class",
    parms = list(prior = c(0.8, 0.2)),
    control = rpart::rpart.control(
      maxdepth = 8,
      minbucket = 5,
      cp = 0.001,
      xval = 0
    )
  )
}

#' Expand pattern codes back into their fields.
#' @param pattern Digit strings, one digit per field.
#' @return Data frame with the columns used for fitting and prediction.
pattern_rows <- function(pattern) {
  digits <- as.integer(unlist(strsplit(pattern, "", fixed = TRUE)))
  out <- as.data.frame(matrix(digits, ncol = length(all_fields), byrow = TRUE))
  setNames(out, all_fields)
}

#' Estimate how much a finding resembles the labelled real ones.
#' @param tree Result of train_field.
#' @param data Coarse rows.
#' @return Uncalibrated score between zero and one.
field_score <- function(tree, data) {
  as.numeric(predict(tree, data, type = "prob")[, "real"])
}
