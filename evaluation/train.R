#' Rebuild R/field.csv and its readable rules from the tuning table. Never reads held-out data.
#' Usage from the checkout root: Rscript --vanilla evaluation/train.R
.libPaths(c(".library", .libPaths()))
source("R/ladder.R")
source("R/field.R")
places <- read.csv(
  "evaluation/tuning.csv",
  colClasses = c(patterns = "character"),
  na.strings = character()
)
write.csv(field_table(places), "R/field.csv", row.names = FALSE, quote = FALSE)
rules <- capture.output(rattle::asRules(train_field()))
writeLines(trimws(rules, which = "right"), "docs/field-rules.txt")
