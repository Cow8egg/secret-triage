# Running and troubleshooting

## Install

Use [R 4.6.2](https://cran.r-project.org/) with its recommended rpart 4.1.27 package. Linux needs Make, C/C++ build tools, pkg-config, libxml2 and ICU development packages. macOS needs Xcode Command Line Tools and the corresponding CRAN build prerequisites for compiled packages. Git is required for the benchmark. Use a UTF-8 locale. Native Windows and junction traversal are unsupported. Use a Linux container for the synthetic challenge on other platforms.

`make deps` runs [install.R](../install.R). It reuses matching installed versions and downloads missing CRAN sources over HTTPS in [dependency order](../packages.lock), verifying the recorded SHA-256 digests before installation in `.library/`. The only network steps are explicitly fetching dependencies, images or CI tools. Run `bash ci/quality.sh` with Air 0.13.0 installed for formatting, syntax, lintr and codetools checks. The Linux x86_64 CI script can fetch a checksum-pinned Air binary.

If a build cannot find headers, check `pkg-config --modversion libxml-2.0 icu-uc` and your compiler. If a tree is unavailable, the scanner reports fallback. Check R, rpart and rattle versions and run `make deps` followed by `Rscript --vanilla triage.R evaluate`. Evaluation fails if model support is missing. Run `make guard.so` before scanning if the compiled guard was cleaned.

## Input and output boundaries

The trusted working directory is this tool's root, including its code, packages and compiled guard. Never execute it from inside untrusted source. Only an operator selecting a relative path can start a real scan. Use a dedicated checkout with no nested mounts or concurrent writers. The native helper opens path components relative to directory descriptors, refuses absolute paths, empty components, dot components and links, and accepts only single-link regular files. It does not isolate a malicious local administrator, mounts, concurrent content changes or memory inspection. Filesystem order is stable for an unchanged input. No atomic snapshot is taken.

`scan` includes all entries under the requested path. `repo` omits entries named `.git` and counts them separately. Run Gitleaks separately for history, for example via the release workflow on a project you control. Do not copy an external repository into a CI release checkout.

No line, token, filename, preview, hash, serialized model, environment dump or telemetry is emitted. Source bytes are held for the current parse. R garbage collection does not guarantee erasure, so protect process memory, crash dumps and swap. No file is sent to any service. Avoid passing sensitive filenames through command arguments. Select their parent directory instead. Use `Rscript --vanilla` to avoid saved workspaces and startup files.

Locations are opt-in. An alias like `./3/2` means the third child of the selected directory, then its second child, in one-based bytewise sorted UTF-8 order including hidden entries. Omit .git in repo mode. A single selected file is `.`. Locations should stay off CI logs. Line numbers start at one. Use the same input without concurrent changes. A file identifier alone cannot reveal original names.

### Partial coverage

`INCOMPLETE` takes precedence even with findings. Check read permission, text encoding, guard availability and these ceilings. Counts represent skipped entries or subtrees, not an estimate of files in an unreadable directory.

| Scope | Ceiling |
| --- | ---: |
| UTF-8 regular file | 1 MiB |
| Line | 4,096 bytes |
| Whole selection | 1 GiB, 100,000 entries, 50,000 candidates |
| Directory | 16,384 children, 64 levels below selection |

NUL bytes, invalid UTF-8, unreadable entries, unsupported files and links cause partial coverage. Other binary content can resemble text. Split oversized selections into smaller explicit scans or use an appropriate independent scanner. Files with oversized lines require separate review. A complete scan only confirms processing within scope. The detectors may miss multiline, encoded, obfuscated, unfamiliar or context-free values. Key boundaries are hints and do not parse key bodies. Scores outside the synthetic distribution can be misleading. A low score never authorizes release.

## Offline container and Kubernetes drill

Build with Docker from the checkout root. The build context is allowlisted. Dependencies are fetched during the build.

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
