import io
import sys
import unittest
import urllib.error
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).parent))
import fsd50k


def refused(code):
    return urllib.error.HTTPError("https://example.invalid", code, "refused", {}, None)


class FetchRetryTest(unittest.TestCase):
    def fetch(self, *replies):
        with mock.patch("urllib.request.urlopen", side_effect=replies) as opened, mock.patch("time.sleep"):
            try:
                return fsd50k.get("https://example.invalid", 0, 1), opened.call_count
            except urllib.error.HTTPError as error:
                return error.code, opened.call_count

    def test_a_passing_server_error_is_retried(self):
        self.assertEqual((b"ok", 3), self.fetch(refused(504), TimeoutError(), io.BytesIO(b"ok")))

    def test_a_missing_file_is_not_retried(self):
        self.assertEqual((404, 1), self.fetch(refused(404)))

    def test_a_server_that_stays_down_still_fails(self):
        self.assertEqual((504, 5), self.fetch(*[refused(504)] * 5))


if __name__ == "__main__":
    unittest.main()
