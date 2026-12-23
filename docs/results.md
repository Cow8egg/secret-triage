# Measurements

Three local runs of the container image on Linux arm64, R 4.6.2, in a virtual machine shared with other workloads. Wall time includes startup, fitting the tree and shutdown. Peak memory is the resident high-water mark of the process. For ranking quality on real code see [Results on real code](real-code.md).

## A real repository

One run each on [Flask](https://github.com/pallets/flask), a full clone with 5,607 commits, with `--allow-binary`.

| Mode | Wall seconds | Peak MiB | Read | Findings |
| --- | ---: | ---: | --- | ---: |
| `repo` | 1.2 | 106 | 231 files, 1.8 MB | 170 |
| `history` | 7.4 | 124 | 9,434 file changes, 15.8 MB of diff | 689 |

The history run returned 2, because five added lines were too long or not valid UTF-8.

## Synthetic document

| Order | Wall seconds | Peak MiB | Last planted rank |
| --- | --- | --- | ---: |
| Synthetic tree | 0.425, 0.843, 0.476 | 77.3, 76.6, 77.6 | 60 |
| Rules | 0.293, 0.526, 0.272 | 75.3, 77.2, 75.2 | 150 |

The `demo` command shuffles 400 lines of 129 characters with seed 52000, 52,000 characters in total. It plants 40 values among 180 decoy lines, and both orders return all 220 candidates. "Last planted rank" is how many candidates a reader opens before seeing all 40. Only the verifier knows that number. The rank difference shows what the original tree learned from its own kind of data. It did not carry over to real code.

The verifier also removes every reviewed line in memory and searches the rest for each planted value. No credential is tested or guessed. The rules path loads no model packages.

## Synthetic working tree

| Order | Scan and rank seconds | Total wall seconds | Peak MiB |
| --- | --- | --- | --- |
| Tree | 12.531, 10.537, 13.479 | 14.262, 11.262, 15.226 | 103.6, 103.3, 103.4 |
| Rules | 11.136, 12.863, 9.314 | 12.095, 13.975, 10.230 | 103.3, 103.3, 103.3 |

`benchmark` creates 5,000 files of 200 lines in 1,000 directories and plants 500 values with seed 54683. Six families rotate: assignments, bearer context, URL passwords, key boundaries, provider prefixes and token shapes. Every run located 500 of 500 at the exact file and line, read 49,996,734 bytes and skipped nothing. The first timing column leaves out fixture creation, training and cleanup.

The differences between rows are smaller than the noise. Alternating this version with the previous one in the same container gave these times, so the added features did not visibly slow the scan.

| Version | Scan and rank seconds, three alternating runs |
| --- | --- |
| Previous | 9.735, 10.425, 11.732 |
| This one | 9.972, 9.962, 11.892 |

This workload has repetitive clean lines and small files. It does not predict throughput on a large monorepo with minified files, slow storage or millions of findings.
