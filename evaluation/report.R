#' Score every ordering on hand-labelled open source projects, offline.
#'
#' Usage from the checkout root:
#'   Rscript --vanilla evaluation/report.R tuning|heldout
#' Reads only the coarse tables in this directory. A "place" is one labelled
#' credential or one other source line with at least one finding.
split <- commandArgs(TRUE)
stopifnot(length(split) == 1L, split %in% c("tuning", "heldout"))
.libPaths(c(".library", .libPaths()))
for (file in c("detect", "scan", "ladder", "model", "field")) {
  source(file.path("R", paste0(file, ".R")))
}

#' Load one split.
#' @param name Table name without extension.
#' @return Places with patterns as text.
read_places <- function(name) {
  out <- read.csv(
    file.path("evaluation", paste0(name, ".csv")),
    colClasses = c(patterns = "character"),
    na.strings = character()
  )
  stopifnot(all(out$label %in% c("T", "F", "X", "unlabelled")), out$n > 0)
  out
}
places <- read_places(split)
real <- places$label == "T"
seen <- nzchar(places$patterns)
codes <- strsplit(places$patterns, "+", fixed = TRUE)
row <- rep(seq_along(codes), lengths(codes))
data <- pattern_rows(unlist(codes))

#' Give each place the best priority among its findings.
#' @param value One number per finding.
#' @return One number per place, NA for places without a finding.
best <- function(value) {
  out <- rep(NA_real_, nrow(places))
  top <- tapply(value, row, max)
  out[as.integer(names(top))] <- top
  out
}
rank_tiers <- c(likely_dummy = 0, uncertain = 1, sensitive = 2)
risk <- tiers(data, train_ladder())
tier <- rank_tiers[risk$tier]
rules <- baseline(data)
original <- score(train_tree(), data)

if (split == "heldout") {
  learned <- field_score(train_field(), data)
} else {
  # On tuning data, score every project with a tree that never saw it.
  set.seed(4127)
  projects <- unique(places$project)
  fold <- sample(rep(1:10, length.out = length(projects)))
  learned <- numeric(nrow(data))
  for (k in 1:10) {
    out <- places$project %in% projects[fold == k]
    tree <- train_field(field_table(places[!out, ]))
    learned[out[row]] <- field_score(tree, data[out[row], ])
  }
}
orders <- list(
  "file order" = best(rep(0, nrow(data))),
  "rules" = best(rules),
  "synthetic tree" = best(original),
  "tiers, rules" = best(tier * 100 + rules),
  "tiers, real-code tree" = best(tier * 10 + learned)
)

#' Trace expected real places against places read, sharing ties evenly.
#' @param priority Priorities of one project.
#' @param n Number of places per row.
#' @param hit Whether each row is real.
#' @return Cumulative places and real places after each group of ties.
curve <- function(priority, n, hit) {
  group <- factor(-priority)
  data.frame(
    read = c(0, cumsum(tapply(n, group, sum))),
    real = c(0, cumsum(tapply(n * hit, group, sum)))
  )
}

#' Count reads until a share of the detected real places was seen.
#' @param line Result of curve.
#' @param share Wanted share.
#' @return Expected number of reads.
reads_for <- function(line, share) {
  need <- share * max(line$real)
  at <- which(line$real >= need - 1e-9)[1]
  part <- (need - line$real[at - 1]) / (line$real[at] - line$real[at - 1])
  line$read[at - 1] + part * (line$read[at] - line$read[at - 1])
}

#' Bootstrap whole projects, because findings in one project are related.
#' @param values One number per project.
#' @return Mean and 95 percent percentile interval as text.
interval <- function(values, digits = 1) {
  set.seed(9013)
  draws <- replicate(4000, mean(sample(values, replace = TRUE)))
  sprintf(
    "%.*f [%.*f, %.*f]",
    digits,
    mean(values),
    digits,
    quantile(draws, 0.025),
    digits,
    quantile(draws, 0.975)
  )
}
total <- function(keep) sum(places$n[keep])
percent <- function(a, b) sprintf("%.1f%%", 100 * a / b)
leak <- places$gitleaks == 1
index <- split(seq_len(nrow(places)), places$project)
with_real <- index[vapply(index, function(k) any(real[k]), logical(1))]
found <- with_real[
  vapply(with_real, function(k) any(real[k] & seen[k]), logical(1))
]

cat("split", split, "projects", length(index), "with real", length(with_real))
cat(" real places", total(real), "\n\nDetection\n")
for (tool in list(
  list("secret-triage", seen),
  list("gitleaks 8.30.1", leak),
  list("either", seen | leak)
)) {
  on <- tool[[2]]
  recall <- vapply(
    with_real,
    function(k) sum((places$n * (real & on))[k]) / sum((places$n * real)[k]),
    0
  )
  cat(sprintf(
    "%-16s reported %6d  real %5d  recall %s  precision %s  labelled-only precision %s\n",
    tool[[1]],
    total(on),
    total(on & real),
    percent(total(on & real), total(real)),
    percent(total(on & real), total(on)),
    percent(total(on & real), total(on & places$label != "unlabelled"))
  ))
  cat(sprintf(
    "%-16s mean recall per project, percent %s\n",
    "",
    interval(100 * recall)
  ))
}

cat("\nShare of a project's queue read until 90% of its detected real places\n")
cat("projects", length(found), " mean percent with 95% interval\n")
shares <- lapply(orders, function(priority) {
  vapply(
    found,
    function(k) {
      k <- k[seen[k]]
      line <- curve(priority[k], places$n[k], real[k])
      100 * reads_for(line, 0.9) / max(line$read)
    },
    0
  )
})
for (name in names(orders)) {
  cat(sprintf("%-22s %s\n", name, interval(shares[[name]])))
}
gain <- shares[["rules"]] - shares[["tiers, real-code tree"]]
cat("rules minus real-code tree, points", interval(gain), "\n")
cat(
  "real-code tree better in",
  sum(gain > 0.05),
  "projects, worse in",
  sum(gain < -0.05),
  ", equal in",
  sum(abs(gain) <= 0.05),
  "\n"
)

cat("\nSame reading budget as Gitleaks, projects where it reports anything\n")
budget <- with_real[vapply(with_real, function(k) any(leak[k]), logical(1))]
at_budget <- function(priority) {
  vapply(
    budget,
    function(k) {
      reads <- sum(places$n[k][leak[k]])
      mine <- k[seen[k]]
      if (!length(mine)) {
        return(0)
      }
      line <- curve(priority[mine], places$n[mine], real[mine])
      got <- approx(line$read, line$real, min(reads, max(line$read)))$y
      100 * got / sum((places$n * real)[k])
    },
    0
  )
}
theirs <- vapply(
  budget,
  function(k) {
    100 * sum((places$n * (real & leak))[k]) / sum((places$n * real)[k])
  },
  0
)
cat("projects", length(budget), " mean percent of real places seen\n")
cat(sprintf("%-22s %s\n", "gitleaks", interval(theirs)))
for (name in names(orders)) {
  cat(sprintf("%-22s %s\n", name, interval(at_budget(orders[[name]]))))
}
gap <- at_budget(orders[["tiers, real-code tree"]]) - theirs
cat("real-code tree minus gitleaks, points", interval(gap), "\n")

cat("\nWhere findings land, by hand label\n")
label <- factor(places$label, c("T", "X", "F", "unlabelled"))
level <- factor(
  names(rank_tiers)[best(tier) + 1],
  c("sensitive", "uncertain", "likely_dummy")
)
print(xtabs(places$n ~ level + label, addNA = FALSE))
# The former policy accepted a marker word inside any value.
former <- data$reference == 1 | (data$synthetic == 1 & data$fixture == 1)
data$issued <- ifelse(former, 1, data$issued)
before <- best(rank_tiers[tiers(data, train_ladder())$tier]) == 0
after <- level == "likely_dummy"
cat("former policy, real places in likely_dummy", total(which(before & real)))
cat(" now", total(which(after & real)), "\n")
cat(
  "other places moved back into attention",
  total(which(before & !after & !real))
)
cat("\n")
