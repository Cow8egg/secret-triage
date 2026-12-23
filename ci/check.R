.libPaths(c(".library", .libPaths()))
files <- list.files(
  c(".", "R", "tests", "ci", "evaluation"),
  pattern = "[.]R$",
  full.names = TRUE
)
for (file in files) {
  parse(file)
  checks <- list(
    lintr::assignment_linter(),
    lintr::equals_na_linter(),
    lintr::seq_linter(),
    lintr::any_duplicated_linter(),
    lintr::unnecessary_concatenation_linter(),
    lintr::vector_logic_linter(),
    lintr::T_and_F_symbol_linter()
  )
  issues <- lintr::lint(file, linters = checks)
  if (length(issues)) {
    print(issues)
    stop("lint failed")
  }
}
for (file in list.files("R", "[.]R$", full.names = TRUE)) {
  source(file)
}
codetools::checkUsageEnv(globalenv(), report = function(message) stop(message))
cat("Syntax and lint passed for", length(files), "scripts\n")
