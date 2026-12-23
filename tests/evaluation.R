# Every published real-code number is recomputed from the coarse tables.
stopifnot(identical(readLines("R/field.csv"), {
  places <- read.csv(
    "evaluation/tuning.csv",
    colClasses = c(patterns = "character"),
    na.strings = character()
  )
  capture.output(
    write.csv(field_table(places), row.names = FALSE, quote = FALSE)
  )
}))
rules <- capture.output(rattle::asRules(train_field()))
stopifnot(identical(
  trimws(rules, which = "right"),
  readLines("docs/field-rules.txt")
))
for (split in c("tuning", "heldout")) {
  report <- system2(
    file.path(R.home("bin"), "Rscript"),
    c("--vanilla", "evaluation/report.R", split),
    env = paste0("R_LIBS=", shQuote(paste(.libPaths(), collapse = ":"))),
    stdout = TRUE
  )
  published <- readLines(file.path("docs", paste0("real-code-", split, ".txt")))
  stopifnot(identical(report, published))
}
cat("Training table, readable rules and real-code results reproduced\n")
