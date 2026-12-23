# Learning from review without keeping candidate values

A scanner test can contain a synthetic password or a working password pasted by mistake. A test directory alone cannot tell the difference. This local review layer estimates which candidates need attention. It never authenticates, approves, redacts or edits an operator's file.

| Tier | Operator action |
| --- | --- |
| Sensitive | Review first. Check ownership and exposure through your incident process. |
| Uncertain | Inspect the local source and how the application consumes the value. |
| Likely dummy | Audit separately. Check that the example cannot grant access before publication. |

The primary count includes sensitive and uncertain candidates. The audit and exit code include **every** finding, even when attention is zero. Incomplete coverage always returns 2. A complete scan with findings returns 1. No credential validation, network request or model download occurs during a scan.

## Reproduce a correction

After `make deps` and `make guard.so`, use the following commands on a fresh checkout. Exit 1 is expected for each of the three review runs.

```sh
Rscript --vanilla triage.R review-demo --locations --feedback
Rscript --vanilla triage.R review-demo --locations --feedback --label 12201010000 dummy
Rscript --vanilla triage.R review-demo --locations --feedback --undo
```

The generated seven-finding sandbox (seed 52661) starts with three sensitive, two uncertain and two likely dummies. The label on line 3 changes attention from five to four. Undo restores five. The candidate count stays seven. The tests verify that a different value in a different simulated input with matching features also moves.

For real reviews use `scan` or `repo` with an explicit relative selection in place of `review-demo`. Use `--locations` to see the coarse pattern, or `--json` for the local UI. Both include ordinal locations and should stay off shared logs. The default CLI only prints aggregate counts. Feed back a current pattern with `--label PATTERN sensitive` or `--label PATTERN dummy`. Only complete scans can update feedback. Undo reverses the most recent event across the selected log, even if a different project supplied that event.

## What changes during learning

The original [Rattle ranking experiment](model.md) remains reproducible with `evaluate`. Its top-20 results concern the original tree alone. Working-tree scans now group by estimated risk first and use that tree for ordering within a tier. The [52,000-character challenge](results.md) continues to measure the original ranking comparison.

[Three additional rpart trees](../R/ladder.R) learn from progressively harder synthetic examples using seed 12091. Each stage refits on the cumulative set, including earlier lessons. Depth ceilings are 2, 3 and 4, minimum leaf size is 5, and complexity is 0.005. The trees' sensitive-class proportions receive fixed weights 10%, 30% and 60%. This is supervised learning with reviewer corrections. The scores are not calibrated probabilities of actual access.

1. Begin with 96 examples of unambiguous markers, variable references and operational literals.
2. Expand to 192 including weak literals, test code and deceptive prefixes.
3. Expand to 336 including real-looking values inside assertions and examples. All three stages feed the deployed score.

Eleven digits describe a shared bucket. In order they represent width band, character-class count, entropy band, placeholder indicator, assignment, key boundary, test/example context, operational context, simple variable reference, explicit synthetic marker and structured credential shape. File names never enter the learner. Path components contribute only binary context cues. The remaining flags come from the line and token and do not retain any text. A pattern is shared by many unrelated values.

The attention policy reserves provider-shaped, URI, JWT and key-delimiter candidates, plus operational literals and strings at least 20 characters long with empirical entropy at least four bits per symbol. A dummy vote cannot demote these. For other cases a variable reference or explicit dummy marker in fixture context can enter the likely-dummy tier at a score of at most 0.30. A score of at least 0.80 with no fixture or synthetic cue promotes a candidate. Ambiguous words such as “sample” or “test” alone are insufficient to remove a candidate from attention.

A reviewer correction updates the bucket score to `(ensemble score + sensitive votes) / (1 + all votes)`. Dummy votes can demote eligible buckets at the same 0.30 threshold only with a fixture, synthetic or reference cue. A sensitive vote always wins a conflict. An unmatched pattern cannot be submitted. Undo reconstructs the score from the remaining events. The rule fallback skips the trees and cannot accept feedback.

## Measured failure modes

Run `Rscript --vanilla triage.R curriculum`. [The challenge](../R/challenge.R) uses independently generated data. Each stage's confusion counts are computed by Rattle and checked against a separate table.

| Cumulative stage | Sensitive called dummy out of 100 | Dummy called sensitive out of 100 |
| --- | ---: | ---: |
| 1 | 21 | 20 |
| 2 | 60 | 20 |
| 3 | 21 | 20 |

The second tree learned a shortcut from fixture context. The third recovered from that regression, without improving on stage one on these cases. We used these 200 development examples (seed 69339) to check two policies. A broad marker policy sent 20 sensitive examples and 60 dummies to the secondary queue. Requiring stronger cues sent zero sensitive examples and 40 dummies there. The primary queue grew from 120 to 160. Neither result is an independent generalization estimate.

The separate transfer check (seed 75403) uses 120 new cases with different assignment and code formats. Results before any feedback were as follows.

| Synthetic truth | Sensitive tier | Uncertain | Likely dummy |
| --- | ---: | ---: | ---: |
| Dummy | 0 | 15 | 30 |
| Sensitive | 45 | 15 | 15 |

**Only 60 of 75 sensitive examples reached attention.** All fifteen misses were working-by-construction mock-prefixed passwords in assertions. All 120 remained auditable. A retrospective sensitive correction for that bucket restored the fifteen. Conversely, in the development set, one mistaken dummy correction moved **19 sensitive and 19 harmless** examples sharing the same shape out of attention. [Regression tests](../tests/review.R) reproduce both outcomes. Neither correction is included in the untouched measurements. Review the secondary queue and use an independent scanner before release. Synthetic labels cannot establish real-world recall.

## Feedback privacy and resource limits

Plain CLI scans neither read nor write reviewer state unless `--feedback` is set. Synthetic reviews use `.triage-demo-feedback`. Real selections in one checkout share `.triage-feedback`. Use separate trusted tool checkouts for independent projects or teams. These are local files only. Do not copy them into source control. The logs contain at most 256 records of eleven digits, a single vote and a newline, totaling at most 3,328 bytes per file. They expose coarse patterns, counts and correction order. They contain no values, paths, stable hashes, user IDs, timestamps or serialized models.

[The file guard](../guard.c) rejects links, unexpected ownership, non-0600 permissions, oversized state and stale writes. It locks the local directory during each store operation, checks the previous contents and atomically replaces the file. Concurrent changes may require refreshing the review. Invalid records fail closed. No arbitrary model is loaded. On a full log undo events or reset the corresponding file. To reset, stop reviewers, verify the exact file and remove only that generated log. After forced interruption inspect any `.triage-pending-` file in the checkout. Avoid network filesystems and untrusted local writers.

One local arm64 Mac run of `benchmark` with the full queue classified all 500 planted findings in 5,000 files as needing attention. Scan, context training and ordering took 5.137 seconds and the process reached 128 MiB. A separate cold CLI stress check used `repo --json --feedback` on 5,000 files in 1,000 directories with 199 clean lines and one explicit dummy assignment each. The 637,478-byte report retained all 5,000 ordered line-200 findings with zero attention, exit 1. It took 19.482 seconds and 139.23 MiB peak RSS including startup and JSON. These are single local observations. [Earlier timing series](results.md) cover the original ranking version.
