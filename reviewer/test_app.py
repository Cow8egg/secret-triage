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
                self.assertIn("Review 5", page)
                self.assertNotIn("12201010000", page)
                row = next(
                    block for block in page.split("<article>") if "line 3<" in block
                )
                action = re.findall('value="([0-9]+:dummy)"', row)[0]
                token = queue.token
                request(409, token, action, True)
                request(303, token, action)
                request(409, token, action)
                self.assertIn("Review 4", request(200))
                self.assertEqual(Review(None).data["attention"], 4)
                request(303, queue.token, "undo")
                self.assertIn("Review 5", request(200))
                self.assertEqual(queue.data["labels"], 0)
                self.assertFalse(Path(".triage-feedback").exists())
            finally:
                server.shutdown()
                thread.join()


if __name__ == "__main__":
    unittest.main()
