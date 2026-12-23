# Results on real code

The first version of this project was only tested on data from its own generator. This page measures it on public code labelled by other people, and reports where it loses.

## Data

[Samsung CredData](https://github.com/Samsung/CredData) lists lines in 337 public GitHub projects that a scanner or a person flagged, each with a hand label. It is published under Apache 2.0. Each source file keeps its own project's license, so this repository contains none of them. [fetch.py](../evaluation/fetch.py) downloads the 11,022 labelled files at pinned commits, checks every file against its Git hash, and the whole set has one recorded digest.

- **Real** is label `T`: it looks like a real credential, including credentials in test folders. Nobody checked whether it works.
- **Not real** is `F` (false alarm), `X` (placeholder or example) or no label at all.
- A **place** is one labelled credential, or one other line with a finding. Overlapping labels count once.

The checked-in tables hold a project number, the coarse pattern, the label, whether Gitleaks reported it, and a count. They contain no value, path, line number or project name.

## Split

A hash of the project identifier put 140 projects in the tuning set and 197 in the held-out set before any scoring. Eight held-out files with the same content as a tuning file were removed. Of the 197 held-out projects, 196 have at least one place to score. All choices used the tuning set with ten-fold cross-validation by project: extra features, tree size, class weights, tier rules and detector limits. Commit `6ad5bd6` fixed the detector, tree, policy and scoring script. The held-out set was scored after that, and nothing that affects it has changed since.

Two extra features, for hexadecimal text and checksum words, did not help and were dropped. About forty tree settings were compared.

## Held-out results

Intervals are 95% and resample whole projects, because findings within one project resemble each other.

| Detection | secret-triage | Gitleaks 8.30.1 | Either |
| --- | ---: | ---: | ---: |
| Places reported | 45,255 | 1,694 | 45,569 |
| Real places found, of 6,296 | 4,012 (63.7%) | 1,422 (22.6%) | 4,202 (66.7%) |
| Average per project | 69.6% [65.0, 74.1] | 22.3% [18.6, 26.4] | 73.2% [68.7, 77.5] |
| Reported places that are real | 8.9% | 83.9% | 9.2% |
| Same, counting only labelled places | 24.6% | 90.9% | 25.4% |

| Order | Queue read until 90% of detected real places are seen | Real places seen within Gitleaks' reading budget |
| --- | ---: | ---: |
| File order | 90.0% | 5.1% [3.8, 6.5] |
| Fixed rules | 63.9% [59.2, 68.5] | 23.3% [19.2, 27.6] |
| Tree trained on synthetic data | 60.4% [56.6, 63.8] | 5.3% [4.0, 6.8] |
| **Tree trained on labelled projects** | **32.4% [28.8, 36.3]** | 24.2% [19.9, 28.5] |
| Gitleaks | | **34.4% [29.6, 39.5]** |

The first column averages 173 projects with a detected real place. The second averages 120 projects where Gitleaks reports something. Compared with rules, the tree saves 31.5 points [26.0, 36.7]. It is better in 130 projects, worse in 28 and equal in 15.

## What this shows

- **Reading everything:** the tree roughly halves the work compared with rules.
- **Reading only a few lines:** the tree adds almost nothing over rules, and Gitleaks beats both. Its provider patterns are very precise.
- **The synthetic tree did not transfer.** It barely beat rules on the full queue and lost badly at the top. It remains only as the [original experiment](model.md).

## The likely-dummy queue

| Held-out places | Real | Example | False alarm | No label |
| --- | ---: | ---: | ---: | ---: |
| Sensitive | 1,904 | 159 | 980 | 1,820 |
| Uncertain | 2,103 | 2,180 | 8,776 | 27,073 |
| Likely dummy | 5 | 10 | 192 | 53 |

The former policy put 13 real places in the last row. The current one puts 5 there, at the cost of 26 more harmless places in the main queue. On tuning data it went from 32 to 0 for 11 more. The queue is small because strong evidence is rare in real code. The saving comes from the order, not from hiding.

## Limits

- CredData chose projects and lines partly from scanner output, so absolute precision and recall will differ elsewhere. Lines nobody flagged count as not real, which can make precision look worse than it is.
- Only the labelled files were scanned, not whole repositories.
- Gitleaks was run in its default configuration on the same files, without history.
- The labels follow CredData's own rule that a credential in a test folder counts as real.

## Reproduce

`make test` recomputes every number above from the checked-in tables, offline. `bash evaluation/run.sh` downloads the corpus into a throwaway container, rebuilds both tables and fails on any difference. Raw output: [held-out](real-code-heldout.txt), [tuning](real-code-tuning.txt).
