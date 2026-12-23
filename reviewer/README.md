# Local review console

Use Python 3.12 or later and the [R prerequisites](../docs/operations.md).
From the checkout root, run `make deps` and `make guard.so` once.
Open the address printed by either command below on a trusted single-user machine.

```sh
python3 reviewer/app.py
python3 reviewer/app.py --repo inputs/project --show-paths
```

The first command generates seven practice cases. The second explicitly selects an
approved working tree. Run one at a time. Stop with Ctrl-C. Exit 2 means setup or
model failure. For large inputs, wait for the first scan to finish before opening
the page. Each correction reruns the scan to check the selected pattern still
exists. Use Rescan after changes. A request times out after five minutes. If a
request is interrupted, rescan before voting again.

**Review** combines likely sensitive and uncertain candidates. Check **Likely dummy**
for mistakes, especially weak passwords inside tests. **All** retains every finding.
For real files, `--show-paths` shows file names. Without it, use the
[ordinal and line](../docs/operations.md) to check the original locally. Practice descriptions are built in. No real values or source
text reach the browser. Incomplete scans disable voting.

Votes are shared across matching feature buckets within this tool checkout.
A Sensitive vote takes priority and is saved at once. A Dummy vote first shows
which findings share the shape and how many would move. Save or cancel it there.
At least two Dummy votes are needed before anything moves, including unrelated
values with the same coarse features. Some risky patterns never move. See the [transfer tests](../docs/learning.md).
Practice and real reviews use separate owner-only local files. Undo removes
the most recent vote from that mode. To reset, stop the console and remove
only the corresponding `.triage-demo-feedback` or `.triage-feedback` file.
The release guard rejects residual feedback state. Never commit it.

The console binds only IPv4 loopback on a random port. It serves no files,
runs no browser JavaScript and checks Host, Origin and single-use form tokens.
Any process with local access could still view the queue and submit votes.
Do not expose it through a proxy, shared desktop or public service.
In a container, `--published 8765` listens on that port for use with
`-p 127.0.0.1:8765:8765`. Keep the `127.0.0.1` prefix. Other containers on the
same Docker network can reach the page. Votes disappear with the container.
Use the isolated Kubernetes Job for automated scanning. Its ranking never
reads local feedback unless explicitly enabled.

Run `python3 reviewer/test_app.py` to exercise a real form submission, stale
requests, cross-origin rejection, persistence and undo in a disposable copy.
Only lint tools need the hash-locked Python packages.
