# secret-triage

Which findings should an engineer inspect first? On one 52,000-character synthetic document, the last of 40 planted values appeared at **rank 60 with a small tree and rank 150 with rules**. Both methods returned all 220 candidates.

| One offline pass | Tree | Rules |
| --- | ---: | ---: |
| Candidate reviews | 220 | 220 |
| Planted values found | 40/40 | 40/40 |
| Decoy lines also filtered | 180 | 180 |
| Planted values remaining | 0 | 0 |

Only the verifier knows the position of the final planted value. A reviewer cannot safely stop there. The demo removes every candidate line in memory, including false positives, and checks for residual values. Real scans never modify files. [Full sanitized output](docs/demo.txt)

## Try it

Use Linux or macOS with R 4.6.2 including recommended packages, Make, a C/C++ toolchain, ICU, libxml2 and pkg-config. [Installation and container options](docs/operations.md) cover dependencies and cleanup. From this checkout run the following.

```sh
make deps
make demo
make test
```

Look for `ordering tree`, `characters 52000`, `passes 1`, `reviewed 220`, `missed 0` and `remaining 0`. After dependency installation the demo and tests are offline. Run `Rscript --vanilla triage.R --no-model` for the same fixture with rules only. A missing model also produces `ordering rules (fallback)`. The test suite checks that the low-priority finding survives removal of the model.

## Teach the review queue

After setup, run `python3 reviewer/app.py` with Python 3.12+ and open the printed loopback address. In the synthetic practice queue, mark the local mock on line 3 **Dummy**. Five items in Review become four. All seven stay accessible. Restart to see the saved decision, or use **Undo last vote**.

The [review console](reviewer/README.md) uses three cumulative trees and local corrections. It cannot verify that a credential works. In a separate stress test, 15 of 75 sensitive examples looked like dummy passwords and landed outside the main queue. Read the [learning results and feedback limits](docs/learning.md) before relying on the ranking.

## Scan an approved working tree

Place the authorized checkout under the ignored `inputs/` directory, then run `Rscript --vanilla triage.R repo inputs/project`. This covers hidden, ignored and untracked files too. Git metadata and history are outside this mode. For one file or directory with no Git exclusion use `scan` in place of `repo`. Supply a relative path under this workspace. The default command never searches the machine.

- Exit 0 means no detections with complete coverage, or successful demo/evaluation.
- Exit 1 means findings. Exit 2 takes precedence whenever coverage is incomplete or analysis fails.
- Output contains counts and fixed categories. Add `--locations` only locally for ranked path ordinals and line numbers. [How to resolve ordinals and diagnose skips](docs/operations.md)
- Run `Rscript --vanilla triage.R benchmark` with Git installed for a disposable 5,000-file drill. One local series found all 500 planted locations across 1,000 directories in a median **8.29 seconds** for traversal, detection and ranking. [Trial data and limits](docs/results.md)

```text
explicit input → descriptor checks → bounded detector → coarse features
                                                          ↓
synthetic training families → pruned rpart tree → stable review order
                                                          ↓
separate test families → Rattle rules and confusion     counts only
```

A classifier that suppresses negatives would have dropped five positive candidates from the held-out set. Ordering preserves them. The detector itself missed 15 unlabeled-looking positives on that split. No result here establishes real-world recall. Keep an independent maintained scanner for release checks. The [model card](docs/model.md) explains the errors, ranking comparison and [Rattle rules](docs/rules.txt). The [privacy test](tests/run.R) checks child-process output against a fresh canary and a deliberately contaminated control.

Use `make clean` to remove the compiled file guard. No saved model or workspace is needed.

[GitHub Actions, GitLab CI and local security checks](CI.md)
