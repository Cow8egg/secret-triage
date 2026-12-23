"""Loopback review console for R-generated, value-free summaries."""

import argparse
import json
import re
import secrets
import subprocess
from html import escape
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path
from string import Template
from typing import Any
from urllib.parse import parse_qs

PAGE = Template(Path(__file__).with_name("page.html").read_text(encoding="utf-8"))
TIERS = {
    "sensitive": "Likely sensitive",
    "uncertain": "Uncertain",
    "likely_dummy": "Likely dummy",
}
ACTIONS = ("dummy", "sensitive")
LIMIT = 25
PRACTICE = {
    1: "Explicit placeholder in an assertion",
    2: "Environment reference",
    3: "Local mock with a test-only key",
    4: "Random literal in a fixture",
    5: "Production password assignment",
    6: "Ambiguous default password",
    7: "Provider-shaped key in a test",
}


class Review:
    """Hold only coarse evidence in memory and let the R scanner own all decisions."""

    def __init__(self, path: str | None, names: bool = False):
        self.target = ["review-demo"] if path is None else ["repo", path]
        self.names = ["--names"] if names and path is not None else []
        self.data: dict[str, Any] = {}
        self.token = ""
        self.pending: tuple[str, int] | None = None
        self.refresh()

    def refresh(self, *args: str) -> None:
        """Rescan the same target, accepting incomplete coverage only if explicitly marked."""
        self.pending = None
        self.token = secrets.token_hex(24)
        proc = subprocess.run(
            [
                "Rscript",
                "--vanilla",
                "triage.R",
                *self.target,
                "--json",
                "--feedback",
                *self.names,
                *args,
            ],
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            timeout=300,
        )
        data = json.loads(proc.stdout)
        if proc.returncode != (
            2 if not data["complete"] else int(data["findings"] > 0)
        ):
            if not (self.target == ["review-demo"] and proc.returncode == 0):
                raise ValueError
        for key in ("findings", "attention", "labels", "skipped"):
            if type(data[key]) is not int or data[key] < 0:
                raise ValueError
        if type(data["complete"]) is not bool or len(data["items"]) != data["findings"]:
            raise ValueError
        for item in data["items"]:
            if not (
                item["tier"] in TIERS
                and re.fullmatch(r"[a-z_]{1,24}", item["category"])
                and re.fullmatch(r"\.(?:/[0-9]+){0,65}", item["alias"])
                and re.fullmatch(r"[0-4][1-4][0-4][01]{12}", item["pattern"])
                and isinstance(item.get("path", ""), str)
                and all(type(item[k]) is int and item[k] > 0 for k in ("line", "rank"))
            ):
                raise ValueError
        self.data = data

    def apply(self, token: str, action: str) -> None:
        """Reject stale decisions and derive feature codes only from the displayed scan."""
        if token != self.token:
            raise ValueError
        if action == "undo" and self.data["labels"]:
            self.refresh("--undo")
        elif action == "rescan" or (action == "cancel" and self.pending):
            self.refresh()
        elif action == "confirm" and self.pending:
            self.refresh("--label", self.pending[0], "dummy")
        else:
            index, label = action.split(":")
            if not index.isdecimal() or label not in ACTIONS:
                raise ValueError
            item = self.data["items"][int(index)]
            vote = ("--label", item["pattern"], label)
            if label == "sensitive":
                self.refresh(*vote)
                return
            # A dummy vote can lower other findings. Show which ones first.
            self.refresh("--preview", *vote)
            effect = self.data["preview"]
            for key in ("similar", "moves", "needed"):
                if type(effect[key]) is not int:
                    raise ValueError
            self.pending = (item["pattern"], item["rank"])

    def question(self) -> str:
        """Describe a pending dummy vote and ask for confirmation."""
        if self.pending is None:
            return ""
        code, rank = self.pending
        effect = self.data["preview"]
        ranks = [i["rank"] for i in self.data["items"] if i["pattern"] == code]
        listed = ", ".join(f"#{n}" for n in ranks[:12])
        if len(ranks) > 12:
            listed += f" and {len(ranks) - 12} more"
        if effect["needed"] < 0:
            result = "This pattern is protected. Dummy votes never lower it."
        elif effect["moves"]:
            count = effect["moves"]
            noun = "finding" if count == 1 else "findings"
            result = f"This vote moves {count} {noun} to Likely dummy."
        elif effect["needed"]:
            result = (
                "Nothing moves yet. "
                f'Dummy votes still needed after this one: {effect["needed"]}.'
            )
        else:
            result = "This group is already in Likely dummy."
        return (
            f'<div class="ask" role="alert"><strong>Mark #{rank} as dummy?</strong>'
            f"<p>{result} The vote covers every finding with this shape: {listed}.</p>"
            '<div class="buttons"><button name="action" value="confirm">Save vote</button>'
            '<button name="action" value="cancel">Cancel</button></div></div>'
        )

    def render(self, tab: str, page: int) -> bytes:
        """Render one bounded page. Never send source text or feature codes."""
        data = self.data
        items = data["items"]
        visible = [
            i
            for i, item in enumerate(items)
            if tab == "all" or (item["tier"] == "likely_dummy") == (tab == "dummy")
        ]
        pages = max(1, (len(visible) + LIMIT - 1) // LIMIT)
        page = min(page, pages)
        rows = []
        start, stop = (page - 1) * LIMIT, page * LIMIT
        disabled = "" if data["complete"] else "disabled"
        for i in visible[start:stop]:
            row = items[i]
            tier = row["tier"]
            title = (
                PRACTICE[row["line"]]
                if self.target == ["review-demo"]
                else row["category"].title()
            )
            location = (
                "Sandbox"
                if self.target == ["review-demo"]
                else row.get("path", "File " + row["alias"])
            )
            rows.append(
                f'<article><b>#{row["rank"]}</b><div><strong>{escape(title)}'
                f'</strong><small>{escape(location)} · line {row["line"]}</small></div>'
                f'<span class="{tier}">{TIERS[tier]}</span><div class="buttons">'
                f'<button {disabled} name="action" value="{i}:sensitive">Sensitive</button>'
                f'<button {disabled} name="action" value="{i}:dummy">Dummy</button></div></article>'
            )
        tabs = "".join(
            f'<a href="/{key}/1" class="{"active" if key == tab else ""}">{name} {count}</a>'
            for key, name, count in [
                ("queue", "Review", data["attention"]),
                ("dummy", "Likely dummy", len(items) - data["attention"]),
                ("all", "All", len(items)),
            ]
        )
        return PAGE.substitute(
            mode=(
                "Synthetic practice"
                if self.target == ["review-demo"]
                else "Working tree"
            ),
            coverage=(
                "Complete scan"
                if data["complete"]
                else f'INCOMPLETE · {data["skipped"]} skipped'
            ),
            status="ok" if data["complete"] else "bad",
            labels=data["labels"],
            token=self.token,
            tabs=tabs,
            undo="" if data["labels"] and data["complete"] else "disabled",
            question=self.question(),
            rows="".join(rows) or "<p>No findings in this view.</p>",
            prev=f'<a href="/{tab}/{page-1}">Previous</a>' if page > 1 else "",
            next=f'<a href="/{tab}/{page+1}">Next</a>' if page < pages else "",
            page=page,
            pages=pages,
        ).encode()


def handler(review: Review, published: int = 0) -> type[BaseHTTPRequestHandler]:
    """Restrict the server to same-origin form actions on fixed local routes."""

    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *args: Any) -> None:
            """Never echo request paths or bodies."""
            return

        def do_GET(self) -> None:
            """Display a queue without side effects."""
            self.respond(False)

        def do_POST(self) -> None:
            """Apply one correction then redirect to prevent duplicate submissions."""
            self.respond(True)

        def respond(self, write: bool) -> None:
            """Fail closed on unexpected routes, bodies or model failures."""
            port = published or self.connection.getsockname()[1]
            host = f"127.0.0.1:{port}"
            route = re.fullmatch(r"/(queue|all|dummy)/([1-9][0-9]{0,4})", self.path)
            if self.headers.get_all("Host") != [host] or (
                not route and self.path != "/"
            ):
                self.send_error(403)
                return
            try:
                if write:
                    size = int(self.headers.get("Content-Length", "0"))
                    if not (
                        self.headers.get_all("Origin") == ["http://" + host]
                        and self.headers.get_content_type()
                        == "application/x-www-form-urlencoded"
                        and "Transfer-Encoding" not in self.headers
                        and 0 < size < 256
                    ):
                        raise ValueError
                    fields = parse_qs(
                        self.rfile.read(size).decode("ascii"), max_num_fields=2
                    )
                    review.apply(fields["token"][0], fields["action"][0])
                    self.send_response(303)
                    self.send_header("Location", self.path)
                    body = b""
                else:
                    body = (
                        review.render(route[1], int(route[2]))
                        if route
                        else review.render("queue", 1)
                    )
                    self.send_response(200)
            except (
                ValueError,
                KeyError,
                TypeError,
                IndexError,
                OSError,
                subprocess.SubprocessError,
            ):
                self.send_error(
                    409, "Refresh the page and check the scanner before retrying"
                )
                return
            self.send_header("Cache-Control", "no-store")
            self.send_header("Referrer-Policy", "same-origin")
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.send_header("X-Content-Type-Options", "nosniff")
            self.send_header(
                "Content-Security-Policy",
                "default-src 'none'; style-src 'unsafe-inline'; form-action 'self'; "
                "frame-ancestors 'none'; base-uri 'none'",
            )
            self.end_headers()
            self.wfile.write(body)

    return Handler


class LocalServer(HTTPServer):
    """Serialize updates and bound idle client reads."""

    def get_request(self) -> Any:
        """Limit the time a stalled browser can hold the local queue."""
        sock, addr = super().get_request()
        sock.settimeout(4)
        return sock, addr

    def handle_error(self, *args: Any) -> None:
        """Drop disconnected clients without exposing request details."""
        return


def main() -> int:
    """Start a local practice queue or review an explicit path until Ctrl-C."""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--repo", help="approved relative working tree under this checkout"
    )
    parser.add_argument(
        "--show-paths", action="store_true", help="show file names in the browser"
    )
    parser.add_argument(
        "--published",
        type=int,
        default=0,
        metavar="PORT",
        help="inside a container only: listen on PORT for -p 127.0.0.1:PORT:PORT",
    )
    args = parser.parse_args()
    address = ("0.0.0.0", args.published) if args.published else ("127.0.0.1", 0)
    try:
        review = Review(args.repo, args.show_paths)
        with LocalServer(address, handler(review, args.published)) as server:
            print(
                f"Review at http://127.0.0.1:{server.server_port}/  ·  Ctrl-C to stop",
                flush=True,
            )
            server.serve_forever()
    except KeyboardInterrupt:
        return 0
    except (ValueError, KeyError, TypeError, OSError, subprocess.SubprocessError):
        print(
            "Review unavailable. Check R dependencies, the file guard and the selected scope."
        )
        return 2
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
