#' Install the locked CRAN sources in dependency order into .library.
#' @param runtime Omit development dependencies when called with "runtime".
#' @return Exits nonzero on any failed install or unexpected source digest.
install <- function(runtime) {
  stopifnot(getRversion() == "4.6.2", packageVersion("rpart") == "4.1.27")
  destination <- Sys.getenv("TRIAGE_LIBRARY", ".library")
  dir.create(destination, showWarnings = FALSE)
  lib <- normalizePath(destination)
  .libPaths(c(lib, .libPaths()))
  Sys.setenv(R_LIBS = lib)
  deps <- read.table("packages.lock", header = TRUE, colClasses = "character")
  base <- "https://cran.r-project.org/src/contrib/"
  for (i in seq_len(nrow(deps))) {
    name <- deps$Package[i]
    version <- deps$Version[i]
    installed <- function() {
      tryCatch(packageVersion(name) == version, error = function(e) FALSE)
    }
    if (!installed()) {
      file <- paste0(name, "_", version, ".tar.gz")
      dest <- file.path(tempdir(), file)
      tryCatch(
        download.file(paste0(base, file), dest, quiet = TRUE),
        error = function(e) {
          download.file(paste0(base, "Archive/", name, "/", file), dest)
        }
      )
      stopifnot(tools::sha256sum(dest) == deps$SHA256[i])
      install.packages(dest, repos = NULL, lib = lib, type = "source")
      stopifnot(installed())
    }
    if (runtime && name == "rattle") break
  }
}
install(identical(commandArgs(TRUE), "runtime"))
