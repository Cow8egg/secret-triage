# Measurements

These are three local trials on an arm64 Mac with R 4.6.2. Other workloads were active and the filesystem cache was not cleared. Fresh R processes ran sequentially. Wall time includes startup, fitting when enabled and shutdown. Process peak resident memory uses the OS high-water mark, measured with wait4, in MiB. The repository command also reports its own elapsed scan and ranking time and process high-water mark at that point.

## Document

| Order | Wall seconds | Peak MiB | Last planted rank |
| --- | --- | --- | ---: |
| Tree | 0.954, 0.804, 0.660 | 90.44, 89.88, 90.11 | 60 |
| Rules | 0.447, 0.461, 0.468 | 89.48, 88.91, 90.22 | 150 |

The tree cost an extra 0.343 seconds at the median and placed all 40 positives 90 positions earlier on this fixture. The rules path skips model construction and ML packages. Run `Rscript --vanilla triage.R` and repeat with `--no-model`.

Seed 52000 shuffles 400 fixed-width ASCII lines of 129 characters plus LF, totaling 52,000 characters including whitespace. The answer key is separate. A single detector pass yields 220 candidates. An attempt means one candidate review, capped at 500. No credential validation or guessing takes place. The verifier checks line positions, replaces all reviewed candidate lines in memory and independently searches the result for each planted value. This removes 180 decoy lines along with the 40 targets. The last true rank is known **only after comparing with the answer key**.

## Working tree

Run `Rscript --vanilla triage.R benchmark` and repeat with `--no-model`. Git initializes an empty repository in a fresh private directory. The generator creates 500 pairs of nested directories, each containing ten files of 200 lines. Seed 54683 selects a file and line in each pair. The six rotating families exercise assignments, bearer context, URI userinfo, key boundaries, provider prefixes and JWT shapes. The check compares all observed file ordinals and line numbers with the independent placement plan.

| Order | Scan and rank seconds | Total wall seconds | Process peak MiB |
| --- | --- | --- | --- |
| Tree | 8.427, 8.293, 6.198 | 14.009, 11.465, 8.334 | 135.00, 137.91, 123.61 |
| Rules | 7.767, 5.813, 6.948 | 9.838, 8.105, 9.489 | 129.47, 131.47, 134.50 |

All six runs processed 49,996,734 bytes in 5,000 files, located 500/500 planted entries, skipped zero and excluded one Git administrative directory. The narrower timing excludes tree construction, fixture creation, verification and cleanup. The process peak includes fixture creation. This workload has repetitive clean lines and small files. Results cannot predict throughput on a large monorepo with minified files, binary assets, generated content, slow storage or millions of findings. The working tree includes untracked files. No commit history was inspected in this benchmark.
