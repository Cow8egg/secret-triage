#!/usr/bin/env bash
# Usage: bash ci/container.sh after docker build -t secret-triage:demo .
# Runs the published commands against this checkout, offline and read-only.
set -euo pipefail
image=secret-triage:demo
box=(docker run --rm --network none --read-only --tmpfs /tmp)
scan=("${box[@]}" --user "$(id -u):$(id -g)" -v "$PWD:/app/inputs/repo:ro" "$image")
work=$(mktemp -d "${TMPDIR:-/tmp}/triage.XXXXXX")
ui=
finish() {
  [[ -z $ui ]] || docker rm -f "$ui" > /dev/null
  rm -rf -- "$work"
}
trap finish EXIT
trap 'exit 130' INT TERM
expect() {
  local want=$1 got=0
  shift
  "$@" > "$work/out" || got=$?
  [[ $got == "$want" ]] || { echo "status $got, expected $want" >&2; exit 1; }
}

expect 0 "${box[@]}" "$image"
grep -q '^ordering tree' "$work/out"
grep -q '^last_required 60' "$work/out"
expect 1 "${scan[@]}" repo inputs/repo --paths --allow-binary
grep -q '^ordering tree' "$work/out"
expect 1 "${scan[@]}" history inputs/repo --allow-binary
expect 0 "${scan[@]}" staged inputs/repo
expect 1 "${scan[@]}" repo inputs/repo --sarif --allow-binary
python3 -c 'import json, sys; assert json.load(open(sys.argv[1]))["runs"][0]["results"]' "$work/out"
expect 0 "${scan[@]}" repo inputs/repo --write-baseline --allow-binary
cp "$work/out" "$work/baseline"
chmod 755 "$work"; chmod 644 "$work/baseline"
expect 0 "${box[@]}" --user "$(id -u):$(id -g)" -v "$PWD:/app/inputs/repo:ro" \
  -v "$work/baseline:/app/inputs/known:ro" "$image" \
  repo inputs/repo --baseline inputs/known --allow-binary

ui=$(docker run -d -p 127.0.0.1:8765:8765 --entrypoint python3 "$image" reviewer/app.py --published 8765)
for _ in $(seq 30); do
  if curl -fsS http://127.0.0.1:8765/ > "$work/page" 2> /dev/null; then break; fi
  sleep 1
done
grep -q 'Review 6' "$work/page"
[[ $(curl -s -o /dev/null -w '%{http_code}' -H 'Host: other.invalid' http://127.0.0.1:8765/) == 403 ]]
echo 'Container scan, history, baseline, SARIF and review page passed'
