# Model card and Rattle reproduction

This page documents the original experiment on synthetic data. Its tree orders the `demo` document only. Scans use the [tree trained on labelled open source projects](real-code.md), because this one [did not transfer to real code](real-code.md#what-this-shows).

Run `Rscript --vanilla triage.R evaluate` to regenerate the rules, matrix and ranking comparison with R 4.6.2, rpart 4.1.27 and rattle 5.6.2. [CRAN function reference](https://cran.r-project.org/web/packages/rattle/refman/rattle.html)

## What is measured

Each of three splits has 90 synthetic positives and 105 negatives. Distinct templates use shell assignments, YAML-like fields and JSON-like fields, with separate header and unmarked-text families. Seeds 8251, 8252 and 8253 fix train, validation and final respectively. All variants of each of 15 roots per split stay together. The test checks disjoint groups and templates. Common generators still share length conventions and artificial vocabulary across families.

Across all 585 labeled examples the detector found **225 of 270 positives** (83.3%) and all 315 negatives. The deliberate misses are random values in unmarked prose. Negatives include UUIDs, content hashes, sample IDs, placeholders and random test data. These are challenging *candidates*, not an estimate of normal repository prevalence. The final set had 75 detected positives and 105 detected negatives.

## Ranking among final candidates

| Actual class | Predicted other | Predicted review |
| --- | ---: | ---: |
| Other | 97 | 8 |
| Review | 5 | 70 |

The five false negatives were long contextual positives resembling digest strings. Eight generated strings resembled contextual positives. The majority class per leaf is used only for this table. Nothing is hidden based on that decision.

| First 20 reviews | True positives | Precision | Recall among 75 candidates | Recall among 90 total positives |
| --- | ---: | ---: | ---: | ---: |
| Rules | 4 | 20% | 5.3% | 4.4% |
| Tree | 20 | 100% | 26.7% | 22.2% |

The baseline adds 10 for a key delimiter, 2 for an assignment, the entropy band and width band, then subtracts 5 for a placeholder. The tree uses review-class leaf frequency. Ties use stable detector order, with a seeded shuffle for synthetic evaluation. Scores are uncalibrated. A high score is a review suggestion.

## Training and interpretation

For this tree, only width (cut points 12, 20, 32, 48), character-class count, empirical Shannon entropy band (2, 3, 4, 5 bits per symbol), placeholder, assignment and key-boundary flags reach the model. The same code fits from synthetic features for every run. No serialized model, path, source group, line number or value enters prediction.

The classification tree has a maximum depth of four and at least six observations per leaf. Cost-complexity pruning tries 0.08, 0.04, 0.02 and 0.01 in order. Validation minimizes mean squared probability error, preferring the first tie. The selected 0.02 retains all four splits of the small initial tree. The final split is reserved for reporting. [Rule 15](rules.txt) routes a non-placeholder assignment under 32 characters to a leaf with 60 review labels out of 60. That pattern can fail on short dummy assignments. Delimiters, provider formats, URI credentials and JWT-shaped tokens are covered in the repository drill but underrepresented in training.

[Tests](../tests/run.R) compare rule text with a direct `rattle::asRules` call on the trained tree and the checked-in artifact. They compare `rattle::errorMatrix` with direct predictions, independent counts and expected totals. Rules are display text only.

## The tree used for scans

[field.R](../R/field.R) fits one rpart tree of depth eight at most from [field.csv](../R/field.csv), which holds 977 coarse patterns with a real and an other weight. Weights shrink large projects by the square root of their size, and the real class gets a prior of 0.2. The result has 46 leaves. [Its rules](field-rules.txt) are printed by rattle and compared with the fitted tree in `make test`. The scores are not probabilities.

## Optional Rattle desktop walkthrough

Headless package work was verified. The [desktop GUI](https://togaware.com/projects/rattle/) was unavailable on the test machine. These steps are a walkthrough, with no GUI execution or exported GUI log claimed.

1. Run `Rscript --vanilla triage.R export` once. The new private `synthetic/` directory contains train, validation and final CSVs with only features and label. Existing output is refused.
2. Open train.csv as CSV in Rattle. Set label as the categorical target and all six numeric fields as inputs. Disable random repartitioning. Build a classification tree under Model with the controls above.
3. Use the GUI log to inspect and export the generated R. Remove machine paths and session details locally. Compare the predictor list, pruning and class order with [model.R](../R/model.R). If a control is unavailable or the constant key column is omitted, record that difference.
4. Use the validation CSV for pruning and the final CSV as separate evaluation data. If the GUI only supports random splits, run the reviewed exported script against the separate tables in a clean R session. Compare counts and paths with the headless report. Never open real scan data in the GUI.
