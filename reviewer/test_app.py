"""Exercise real R feedback through HTTP in a private disposable checkout."""

import os
import re
import shutil
import tempfile
import threading
import unittest
from http.client import HTTPConnection
from pathlib import Path
from urllib.parse import urlencode

from app import LocalServer, Review, handler


class Session(unittest.TestCase):
    """Test origin checks, corrections, persistence and recovery as a reviewer."""

    def test_vote(self) -> None:
        """A valid vote changes the next queue. A replay or foreign site cannot."""
        root = Path.cwd()
        with tempfile.TemporaryDirectory() as temp:
            for name in ("guard.so", "triage.R"):
                shutil.copyfile(name, Path(temp) / name)
            shutil.copytree("R", Path(temp) / "R")
            if (root / ".library").is_dir():
                (Path(temp) / ".library").symlink_to(root / ".library")
            os.chdir(temp)
            try:
                self.exercise()
            finally:
                os.chdir(root)

    def exercise(self) -> None:
        """Start the HTTP listener on an assigned port without a browser."""
        queue = Review(None)
        with LocalServer(("127.0.0.1", 0), handler(queue)) as server:
            thread = threading.Thread(target=server.serve_forever, daemon=True)
            thread.start()
            port = server.server_port

            def request(
                code: int, token: str = "", action: str = "", foreign: bool = False
            ) -> str:
                client = HTTPConnection("127.0.0.1", port, timeout=60)
                try:
                    if token:
                        origin = (
                            "https://other.invalid"
                            if foreign
                            else f"http://127.0.0.1:{port}"
                        )
                        client.request(
                            "POST",
                            "/",
                            urlencode(dict(token=token, action=action)),
                            {
                                "Origin": origin,
                                "Content-Type": "application/x-www-form-urlencoded",
                            },
                        )
                    else:
                        client.request(
                            "GET",
                            "/",
                            headers={"Host": "other.invalid"} if foreign else {},
                        )
                    response = client.getresponse()
                    self.assertEqual(response.status, code)
                    return response.read().decode()
                finally:
                    client.close()

            try:
                request(403, foreign=True)
                page = request(200)
                self.assertIn("Review 6", page)
                self.assertIsNone(re.search("[0-4]{3}[01]{12}", page))

                def dummy(page: str) -> str:
                    row = next(
                        block for block in page.split("<article>") if "line 3<" in block
                    )
                    return str(re.findall('value="([0-9]+:dummy)"', row)[0])

                token = queue.token
                request(409, token, dummy(page), True)
                request(409, token, "confirm")
                request(303, token, dummy(page))
                request(409, token, dummy(page))
                page = request(200)
                self.assertIn("Nothing moves yet. 1 more dummy vote", page)
                self.assertEqual(queue.data["labels"], 0)
                request(303, queue.token, "cancel")
                self.assertNotIn("Save vote", request(200))
                request(303, queue.token, dummy(page))
                request(303, queue.token, "confirm")
                page = request(200)
                self.assertIn("Review 6", page)
                request(303, queue.token, dummy(page))
                self.assertIn("This vote moves 1 finding", request(200))
                request(303, queue.token, "confirm")
                self.assertIn("Review 5", request(200))
                self.assertEqual(Review(None).data["attention"], 5)
                request(303, queue.token, "undo")
                self.assertIn("Review 6", request(200))
                request(303, queue.token, "undo")
                self.assertEqual(queue.data["labels"], 0)
                self.assertFalse(Path(".triage-feedback").exists())
            finally:
                server.shutdown()
                thread.join()


if __name__ == "__main__":
    unittest.main()
