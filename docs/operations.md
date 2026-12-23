# Running and troubleshooting

## Install

Use [R 4.6.2](https://cran.r-project.org/) with its recommended rpart 4.1.27 package. Linux needs Make, C/C++ build tools, pkg-config, libxml2 and ICU development packages. macOS needs Xcode Command Line Tools and the corresponding CRAN build prerequisites for compiled packages. Git is required for the benchmark. Use a UTF-8 locale. Native Windows and junction traversal are unsupported. Use a Linux container for the synthetic challenge on other platforms.

`make deps` runs [install.R](../install.R). It reuses matching installed versions and downloads missing CRAN sources over HTTPS in [dependency order](../packages.lock), verifying the recorded SHA-256 digests before installation in `.library/`. The only network steps are explicitly fetching dependencies, images or CI tools. Run `bash ci/quality.sh` with Air 0.13.0 installed for formatting, syntax, lintr and codetools checks. The Linux x86_64 CI script can fetch a checksum-pinned Air binary.

If a build cannot find headers, check `pkg-config --modversion libxml-2.0 icu-uc` and your compiler. If a tree is unavailable, the scanner reports fallback. Check R, rpart and rattle versions and run `make deps` followed by `Rscript --vanilla triage.R evaluate`. Evaluation fails if model support is missing. Run `make guard.so` before scanning if the compiled guard was cleaned.

## Modes and exit codes

| Mode | Reads |
| --- | --- |
| `repo PATH` | Working tree, including hidden, ignored and untracked files, without `.git` |
| `staged PATH` | Lines added to the Git index |
| `history PATH` | Lines added in every commit reachable from any ref |
| `scan PATH` | One file or folder with no exclusion |

Exit 0 means no findings with complete coverage. Exit 1 means findings. Exit 2 means coverage was incomplete or the run failed, and takes precedence.

A pre-commit hook can run `staged`. Any finding stops the commit, so record reviewed ones in a baseline first.

```sh
#!/bin/sh
exec docker run --rm --network none -v "$PWD:/app/inputs/repo:ro" secret-triage:demo \
  staged inputs/repo --paths --baseline inputs/repo/.secret-triage-baseline
```

`history` skips changes that exist only in a merge resolution. Git attributes can mark a text file as binary, which counts as incomplete unless you pass `--allow-binary`. The tool turns off external diff programs, text converters, file monitors, hooks and signature checks, so a scanned repository cannot start a program.

### Baseline

```sh
docker run --rm --network none -v "$PWD:/app/inputs/repo:ro" secret-triage:demo \
  repo inputs/repo --write-baseline --allow-binary > .secret-triage-baseline
```

With `--baseline FILE`, known findings are counted but not listed, and exit 1 means there is a new one. Moving a line changes nothing. Renaming the file, adding a second copy or replacing the value makes it new. Each row holds a salted digest of the file name, family and pattern, plus two hexadecimal digits derived from the value. One in 256 of all possible values shares those digits, so they cannot confirm a guess. For the same reason one replacement in 256 with the same shape goes unnoticed. Review a baseline before accepting it, because it accepts real secrets too.

### SARIF

`--sarif` prints SARIF 2.1.0 with file names, lines, tier and review position. With a baseline it lists only new findings. Most code scanning services limit how many results they accept, and this tool reports many low-priority ones, so combine it with `staged` or a baseline.

## Input and output boundaries

The trusted working directory is this tool's root, including its code, packages and compiled guard. Never execute it from inside untrusted source. Only an operator selecting a relative path can start a real scan. Use a dedicated checkout with no nested mounts or concurrent writers. The native helper opens path components relative to directory descriptors, refuses absolute paths, empty components, dot components and links, and accepts only single-link regular files. It does not isolate a malicious local administrator, mounts, concurrent content changes or memory inspection. Filesystem order is stable for an unchanged input. No atomic snapshot is taken.

`--allow-binary` counts binary files as not scanned instead of failing coverage. Without it, one image makes the result incomplete.

`scan` includes all entries under the requested path. `repo` omits entries named `.git` and counts them separately. `staged` and `history` read a Git checkout through `git diff --cached` and `git log --all`. Do not copy an external repository into a CI release checkout.

By default no line, token, filename, preview, hash, serialized model, environment dump or telemetry is emitted. Three options add something on request. `--paths`, `--names` and `--sarif` print file names. `--write-baseline` prints salted digests. No option prints a value. Source bytes are held for the current parse. R garbage collection does not guarantee erasure, so protect process memory, crash dumps and swap. No file is sent to any service. Avoid passing sensitive filenames through command arguments. Select their parent directory instead. Use `Rscript --vanilla` to avoid saved workspaces and startup files.

Locations are opt-in. An alias like `./3/2` means the third child of the selected directory, then its second child, in one-based bytewise sorted UTF-8 order including hidden entries. Omit .git in repo mode. A single selected file is `.`. Locations should stay off CI logs. Line numbers start at one. Use the same input without concurrent changes. A file identifier alone cannot reveal original names.

### Partial coverage

`INCOMPLETE` takes precedence even with findings. Check read permission, text encoding, guard availability and these ceilings. Counts represent skipped entries or subtrees, not an estimate of files in an unreadable directory.

| Scope | Ceiling |
| --- | ---: |
| UTF-8 regular file | 4 MiB |
| Line | 4,096 bytes |
| Whole selection | 1 GiB, 100,000 entries, 50,000 candidates |
| Directory | 16,384 children, 64 levels below selection |

NUL bytes, invalid UTF-8, unreadable entries, unsupported files and links cause partial coverage. A file with an unreadable line still reports findings from its other lines. Other binary content can resemble text. Split oversized selections into smaller explicit scans or use an appropriate independent scanner. Oversized lines require separate review. A complete scan only confirms processing within scope. The detectors may miss multiline, encoded, obfuscated, unfamiliar or context-free values. Key boundaries are hints and do not parse key bodies. Scores outside the synthetic distribution can be misleading. A low score never authorizes release.

## Offline container and Kubernetes drill

Build with Docker from the checkout root. The build context is allowlisted. On Linux, add `--user "$(id -u):$(id -g)"` to scans if your files are not readable by other users. Dependencies are fetched during the build.

```sh
docker build -t secret-triage:demo .
docker run --rm --network none --read-only --tmpfs /tmp secret-triage:demo
docker run --rm --network none --read-only --tmpfs /tmp secret-triage:demo --no-model
```

For a disposable local kind cluster, use a unique name, a new kubeconfig and an explicit context. Run the following in Bash with kind, kubectl and Docker available. The [Job](../job.yaml) uses the local image only, runs non-root with no service account token and writes only to a bounded temporary volume. The demo has no network calls. Network isolation at the cluster level depends on the CNI.

```bash
(
  set -eu
  scratch=$(mktemp -d)
  name="triage-$(basename "$scratch" | tr -dc 'a-z0-9' | tail -c 10)-$$"
  export KUBECONFIG="$scratch/config"
  trap 'rm -rf -- "$scratch"' EXIT
  kind create cluster --name "$name" --kubeconfig "$KUBECONFIG" --wait 120s
  trap 'kind delete cluster --name "$name" --kubeconfig "$KUBECONFIG"; rm -rf -- "$scratch"' EXIT
  kind load docker-image secret-triage:demo --name "$name"
  job=$(kubectl --context "kind-$name" create -f job.yaml -o name)
  kubectl --context "kind-$name" wait --for=condition=complete "$job" --timeout=150s
  kubectl --context "kind-$name" logs "$job"
)
```

On an interrupted cluster run check `kind get clusters` and delete only your recorded disposable cluster by its exact name with its temporary kubeconfig. Remove the demo image with `docker image rm secret-triage:demo` when done. Local cleanup is `make clean`. Remove only this checkout's generated `.library/` and `synthetic/` if no longer needed. The benchmark removes its private generated directory on return and ordinary R errors. After forced termination inspect the exact residual `triage-bench-` directory before removing it. Never delete the selected input.
