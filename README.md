# secret-triage

Secret scanners leave you with a long list. secret-triage tells you which finding to open first, shows the rule behind that choice, and never drops a finding.

**Tested on open source projects it had never seen, it halves the reading.** To see 90% of the real credentials it detected, you read the first 32% of its queue. Sorted by fixed rules, you read 64%.

| 185 unseen projects with hand-labelled credentials | secret-triage | Gitleaks 8.30.1 |
| --- | ---: | ---: |
| Real credentials found, average per project | **70%** | 22% |
| Reported lines that are real | 9% | **84%** |
| Real credentials seen if you read only as many lines as Gitleaks reports | 24% | **34%** |

So use Gitleaks to block commits, and this when you have to work through everything. The labels come from [Samsung CredData](https://github.com/Samsung/CredData). [Method, intervals and where the tree loses](docs/real-code.md)

## Try it on your repository

You only need Docker. The scan runs offline and cannot write to your code.

```sh
docker build -t secret-triage:demo https://github.com/Cow8egg/secret-triage.git
cd your-project
docker run --rm --network none -v "$PWD:/app/inputs/repo:ro" secret-triage:demo \
  repo inputs/repo --paths --allow-binary
```

```text
   1  sensitive     delimiter   R/benchmark.R:27
   2  sensitive     delimiter   tests/run.R:62
   3  sensitive     assignment  tests/run.R:197
```

Those are the first lines for this repository, whose tests build fake secrets. Values are never printed. Replace `repo` with `staged` for a pre-commit check or `history` for every commit. Add `--sarif` for code scanning tools, or `--baseline` so reviewed findings stay quiet. [All modes and exit codes](docs/operations.md)

## Correct it when it is wrong

![Review page asking for confirmation before a dummy vote moves one finding](docs/review.png)

```sh
docker run --rm -p 127.0.0.1:8765:8765 --entrypoint python3 \
  secret-triage:demo reviewer/app.py --published 8765
```

This opens seven practice findings at `http://127.0.0.1:8765/`. A dummy vote covers every finding with the same shape, so the page shows what would move before it saves. One vote never moves anything. Two wrong votes still can. [How votes work](docs/learning.md)

## How it decides

Each value becomes fifteen small numbers such as length band, character mix and "is this a function call". The value is then discarded. A decision tree trained on 140 other labelled projects [orders the queue](docs/field-rules.txt). Only strong evidence marks a finding as a likely dummy: `mock-7` as a password might be real, `mock-7` as an issued token cannot be.

It is written in R because rpart fits a small tree from a [plain CSV](R/field.csv) in moments and rattle prints it as rules you can read. There is no opaque model file.

## Limits

- It missed 36% of the labelled credentials. A clean result proves nothing.
- Five of 4,012 real credentials still landed in "likely dummy". Check that list too.
- "Real" means a person judged the text to be a credential. Nobody tested whether it works.
- Files over 4 MiB, lines over 4,096 bytes and encoded secrets are not read. Skipped input returns exit code 2.

[Model card](docs/model.md) · [Timings](docs/results.md) · [CI](CI.md)
