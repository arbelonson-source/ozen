import asyncio
import json
import os
import socket
import sys
import tempfile
import unittest

import websockets

import download_models as D
import wait_ready as W


def free_port():
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


async def serve(port, code, seen):
    async def handler(ws):
        hello = json.loads(await ws.recv())
        seen.append(hello)
        if hello.get("token") == code:
            await ws.send(json.dumps({"type": "ready", "model": "fake", "version": 1}))
        else:
            await ws.send(json.dumps({"type": "error", "code": "bad_token"}))
    return await websockets.serve(handler, "127.0.0.1", port)


class DirectConnection(unittest.TestCase):
    def connect_options(self, version):
        seen = {}
        real_connect, real_version = websockets.connect, websockets.__version__
        websockets.connect = lambda url, **options: seen.update(options)
        websockets.__version__ = version
        try:
            W.direct_connection("ws://127.0.0.1:1")
        finally:
            websockets.connect, websockets.__version__ = real_connect, real_version
        return seen

    def test_the_probe_bypasses_a_configured_proxy_where_that_is_supported(self):
        self.assertIn("proxy", self.connect_options("15.0.1"))
        self.assertIsNone(self.connect_options("15.0.1")["proxy"])

    def test_older_websockets_get_no_proxy_option(self):
        self.assertNotIn("proxy", self.connect_options("12.0"))


class WaitReady(unittest.TestCase):
    def test_a_server_that_answers_ready_to_the_code_counts(self):
        async def go():
            port, seen = free_port(), []
            server = await serve(port, "right-code", seen)
            try:
                return await W.wait(port, "right-code", 5, lambda t: None), seen
            finally:
                server.close()
        ok, seen = asyncio.run(go())
        self.assertTrue(ok)
        self.assertEqual(seen[0]["type"], "hello")

    def test_a_server_that_starts_late_is_waited_for(self):
        async def go():
            port, seen = free_port(), []
            async def late():
                await asyncio.sleep(1.2)
                return await serve(port, "c", seen)
            starting = asyncio.create_task(late())
            ok = await W.wait(port, "c", 10, lambda t: None, pause=0.3)
            (await starting).close()
            return ok
        self.assertTrue(asyncio.run(go()))

    def test_nothing_listening_gives_up_after_the_time_given(self):
        said = []
        self.assertFalse(asyncio.run(W.wait(free_port(), "c", 0.5, said.append, pause=0.1)))

    def test_a_server_that_refuses_the_code_does_not_count(self):
        async def go():
            port = free_port()
            server = await serve(port, "other", [])
            try:
                return await W.wait(port, "c", 0.5, lambda t: None, pause=0.1)
            finally:
                server.close()
        self.assertFalse(asyncio.run(go()))


class CodeFile(unittest.TestCase):
    def write(self, raw):
        folder = tempfile.mkdtemp()
        path = os.path.join(folder, "pairing-code")
        with open(path, "wb") as f:
            f.write(raw)
        self.addCleanup(lambda: (os.remove(path), os.rmdir(folder)))
        return path

    def test_a_byte_order_mark_and_line_ends_are_not_part_of_the_code(self):
        for raw in (b"abc-123", b"abc-123\n", b"\xef\xbb\xbfabc-123\r\n", b"\xef\xbb\xbf  abc-123  \r\n"):
            with self.subTest(raw=raw):
                self.assertEqual(W.read_code(self.write(raw)), "abc-123")

    def test_the_command_line_answers_a_server_whose_code_file_starts_with_a_byte_order_mark(self):
        path = self.write(b"\xef\xbb\xbffake-code-1\r\n")

        async def go():
            port, seen = free_port(), []
            server = await serve(port, "fake-code-1", seen)
            try:
                child = await asyncio.create_subprocess_exec(
                    sys.executable, "-I", W.__file__, path, str(port), "5",
                    stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.PIPE)
                await asyncio.wait_for(child.communicate(), 60)
                return child.returncode
            finally:
                server.close()
        self.assertEqual(asyncio.run(go()), 0)

    def test_the_probe_asks_for_a_check_so_the_models_are_not_loaded(self):
        async def go():
            port, seen = free_port(), []
            server = await serve(port, "c", seen)
            try:
                await W.wait(port, "c", 5, lambda t: None)
            finally:
                server.close()
            return seen
        self.assertEqual(asyncio.run(go())[0]["purpose"], "check")


class DownloadModels(unittest.TestCase):
    def test_each_model_is_announced_with_its_size_then_fetched_in_order(self):
        said, got = [], []
        def download(name):
            got.append(name)
            return "/cache/" + name
        paths = list(D.fetch(["a/one", "b/two"], said.append, download, lambda name: 1500.0))
        self.assertEqual(got, ["a/one", "b/two"])
        self.assertEqual(paths, ["/cache/a/one", "/cache/b/two"])
        self.assertIn("Downloading the speech model a/one (1,500 MB)", said[0])
        self.assertEqual(said[1], "Downloaded a/one (1,500 MB).")

    def test_an_unknown_size_is_left_out_not_guessed(self):
        said = []
        list(D.fetch(["a/one"], said.append, lambda name: "p", lambda name: None))
        self.assertNotIn("MB", said[0])


if __name__ == "__main__":
    unittest.main()
