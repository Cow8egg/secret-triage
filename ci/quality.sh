#!/usr/bin/env bash
# Usage: bash ci/quality.sh after make deps. CI runners are Linux x86_64.
set -euo pipefail
if ! command -v air >/dev/null || [[ -n ${CI:-} ]]; then
  [[ $(uname -sm) == 'Linux x86_64' ]] || { echo 'Install Air 0.13.0'; exit 2; }
  scratch=$(mktemp -d)
  trap 'rm -rf -- "$scratch"' EXIT
  curl -fsSL --max-time 120 --retry 2 https://github.com/posit-dev/air/releases/download/0.13.0/air-x86_64-unknown-linux-gnu.tar.gz -o "$scratch/air.tar.gz"
  echo "3909b12870df0b6a44e3f40376cd59aca373791c0abedd02dcbda7b136e4573c  $scratch/air.tar.gz" | sha256sum -c -
  tar -xzf "$scratch/air.tar.gz" -C "$scratch"
  export PATH="$scratch/air-x86_64-unknown-linux-gnu:$PATH"
fi
air format --check R tests evaluation install.R triage.R ci/check.R
Rscript --vanilla ci/check.R
