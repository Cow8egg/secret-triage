"""Fetch the hand-labelled CredData corpus at pinned commits into a disposable directory.

Usage: python3 evaluation/fetch.py EMPTY_OUTPUT_DIRECTORY
Only labelled files are downloaded. Git checks every object against the pinned commit
hash. The output contains third-party source code: delete it after scoring.
"""

import argparse
import binascii
import csv
import hashlib
import json
import os
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

LABELS_URL = "https://github.com/Samsung/CredData.git"
LABELS_COMMIT = "0d706cdf264799479729cedc66d21dd80321e912"
SPLIT_SALT = "secret-triage split 1:"
FIELDS = ["split", "project", "file", "first", "last", "label"]


def git(root: Path, *args: str, stdin: bytes | None = None) -> bytes:
    """Run Git without user configuration, prompts, hooks or credential helpers."""
    env = {
        "PATH": os.environ["PATH"],
        "HOME": str(root),
        "GIT_CONFIG_NOSYSTEM": "1",
        "GIT_CONFIG_GLOBAL": "/dev/null",
        "GIT_TERMINAL_PROMPT": "0",
    }
    command = ["git", "-C", str(root), "-c", "core.hooksPath=/dev/null", *args]
    return subprocess.run(
        command, input=stdin, env=env, capture_output=True, check=True, timeout=900
    ).stdout


def fetch(root: Path, url: str, commit: str, *options: str) -> None:
    """Fetch one commit by its hash into a new local repository."""
    root.mkdir(parents=True)
    git(root, "init", "-q")
    git(root, "remote", "add", "origin", url)
    git(root, "fetch", "-q", "--depth=1", *options, "origin", commit)


def blobs(root: Path, wanted: list[str]) -> list[bytes]:
    """Download the listed file contents in one request and read them back."""
    batch = "".join(f"{blob}\n" for blob in wanted).encode()
    git(
        root,
        "-c",
        "fetch.negotiationAlgorithm=noop",
        "fetch",
        "-q",
        "--no-tags",
        "--no-write-fetch-head",
        "--filter=blob:none",
        "origin",
        "--stdin",
        stdin=batch,
    )
    stream = git(root, "cat-file", "--batch", stdin=batch)
    contents = []
    offset = 0
    for blob in wanted:
        end = stream.index(b"\n", offset)
        name, kind, size = stream[offset:end].decode().split()
        start, stop = end + 1, end + 1 + int(size)
        body = stream[start:stop]
        offset = stop + 1
        check = hashlib.sha1(b"blob %d\0" % len(body) + body).hexdigest()
        if (name, kind, check) != (blob, "blob", blob):
            raise ValueError("unexpected object content")
        contents.append(body)
    return contents


def split_of(project: str) -> str:
    """Assign a whole project from its identifier alone, before any scoring."""
    digest = hashlib.sha256((SPLIT_SALT + project).encode()).digest()
    return "tuning" if digest[0] < 102 else "heldout"


def collect(
    scratch: Path, out: Path, key: str, url: str, labels: Path
) -> list[dict[str, str]]:
    """Materialize the labelled files of one project under neutral file names."""
    project = f"{binascii.crc32(bytes.fromhex(key)):08x}"
    table = labels / "meta" / f"{project}.csv"
    with table.open(newline="", encoding="utf-8") as handle:
        rows = list(csv.DictReader(handle))
    if not rows:
        return []
    root = scratch / project
    fetch(root, url, key[:40], "--filter=blob:none")
    wanted = {row["FileID"] for row in rows}
    chosen: dict[str, tuple[str, str]] = {}
    for entry in git(root, "ls-tree", "-r", "-z", key[:40]).split(b"\0"):
        if not entry:
            continue
        meta, raw = entry.split(b"\t", 1)
        mode, _, blob = meta.decode().split()
        file_id = hashlib.sha256(raw).hexdigest()[:8]
        if mode.startswith("100") and file_id in wanted:
            chosen[file_id] = (os.fsdecode(raw), blob)
    if set(chosen) != wanted:
        raise ValueError(f"{project}: labelled files missing from the pinned commit")
    split = split_of(project)
    target = out / split / project
    contents = blobs(root, [blob for _, blob in chosen.values()])
    for (name, _), body in zip(chosen.values(), contents, strict=True):
        destination = target / name
        destination.parent.mkdir(parents=True, exist_ok=True)
        destination.write_bytes(body)
    return [
        {
            "split": split,
            "project": project,
            "file": chosen[row["FileID"]][0],
            "first": row["LineStart"],
            "last": row["LineEnd"],
            "label": row["GroundTruth"],
            "blob": chosen[row["FileID"]][1],
        }
        for row in rows
    ]


def main() -> int:
    """Download, drop files shared across splits and record a content digest."""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("out", type=Path)
    parser.add_argument("--jobs", type=int, default=8)
    args = parser.parse_args()
    args.out.mkdir(parents=True, exist_ok=True)
    if any(args.out.iterdir()):
        parser.error("the output directory must be empty")
    with tempfile.TemporaryDirectory(dir=args.out) as temp:
        scratch = Path(temp)
        labels = scratch / "labels"
        fetch(labels, LABELS_URL, LABELS_COMMIT)
        git(labels, "checkout", "-q", LABELS_COMMIT, "--", "meta", "snapshot.json")
        snapshot = json.loads((labels / "snapshot.json").read_text())

        def work(item: tuple[str, str]) -> list[dict[str, str]]:
            """Retry a single project once, then fail the whole run."""
            for attempt in (1, 2):
                try:
                    return collect(scratch / str(attempt), args.out, *item, labels)
                except (subprocess.SubprocessError, OSError):
                    if attempt == 2:
                        print("failed project", item[1], file=sys.stderr)
                        raise
            raise AssertionError

        with ThreadPoolExecutor(args.jobs) as pool:
            rows = [row for part in pool.map(work, snapshot.items()) for row in part]
    tuned = {row["blob"] for row in rows if row["split"] == "tuning"}
    shared = {
        (row["project"], row["file"])
        for row in rows
        if row["split"] == "heldout" and row["blob"] in tuned
    }
    for project, name in shared:
        (args.out / "heldout" / project / name).unlink()
    rows = [row for row in rows if (row["project"], row["file"]) not in shared]
    content = sorted({f'{r["project"]} {r["file"]} {r["blob"]}' for r in rows})
    digest = hashlib.sha256("\n".join(content).encode("utf-8", "surrogateescape"))
    with (args.out / "labels.csv").open(
        "w", newline="", encoding="utf-8", errors="surrogateescape"
    ) as handle:
        writer = csv.DictWriter(handle, FIELDS, extrasaction="ignore")
        writer.writeheader()
        writer.writerows(rows)
    print("projects", len({r["project"] for r in rows}), "files", len(content))
    print("dropped", len(shared), "held-out files identical to a tuning file")
    print("content sha256", digest.hexdigest())
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
