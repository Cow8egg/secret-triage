#!/usr/bin/env bash
# Usage: bash evaluation/run.sh from the checkout root. Needs Docker and network.
# Downloads the labelled files (about 320 MB) inside a throwaway container,
# rebuilds both coarse tables and fails if they differ from the checked-in ones.
# Nothing from the corpus leaves the container.
set -euo pipefail
docker build -t secret-triage:demo .
docker build -t secret-triage:evaluation evaluation
docker run --rm secret-triage:evaluation '
  set -euo pipefail
  python3 evaluation/fetch.py /tmp/corpus | tee /tmp/fetched
  grep -q ae9ed84cb10df23facab09e876c56435bcd931ae85e47953a3524d50595bdc06 /tmp/fetched
  for split in tuning heldout; do
    Rscript --vanilla evaluation/extract.R /tmp/corpus "$split" "/tmp/$split.csv"
    cmp "/tmp/$split.csv" "evaluation/$split.csv"
    Rscript --vanilla evaluation/report.R "$split"
  done
  echo "Both tables match the checked-in versions."
'
