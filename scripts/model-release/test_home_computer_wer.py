import asyncio
import importlib.util
import json
import tempfile
import unittest
from pathlib import Path

spec = importlib.util.spec_from_file_location("home_computer_wer", Path(__file__).parent / "home-computer-wer.py")
script = importlib.util.module_from_spec(spec)
spec.loader.exec_module(script)


def frame(utterance, text, final):
    return {"utterance": utterance, "text": text, "final": final}


class ScreenLines(unittest.TestCase):
    def test_an_empty_final_keeps_the_last_live_text_as_the_phone_does(self):
        messages = [frame(0, "one", True), frame(1, "two", False), frame(1, "two three", False),
                    frame(1, "", False), frame(1, "", True)]
        self.assertEqual(script.screen_lines(messages), ["one", "two three"])

    def test_a_final_with_words_replaces_the_live_text(self):
        self.assertEqual(script.screen_lines([frame(0, "won", False), frame(0, " one ", True)]), ["one"])

    def test_lines_come_in_utterance_order_and_a_line_never_given_words_is_left_out(self):
        messages = [frame(1, "second", True), frame(0, "first", True), frame(2, "", True)]
        self.assertEqual(script.screen_lines(messages), ["first", "second"])


class StaleReports(unittest.TestCase):
    def test_a_folder_holding_an_earlier_json_report_is_refused_before_streaming(self):
        with tempfile.TemporaryDirectory() as tmp:
            clips, out = Path(tmp, "clips"), Path(tmp, "out")
            clips.mkdir()
            out.mkdir()
            (clips / "refs.jsonl").write_text(json.dumps({"file": "he-00.wav", "ref": "x"}) + "\n", encoding="utf-8")
            (out / "he-00.json").write_text("{}", encoding="utf-8")
            with self.assertRaises(SystemExit) as raised:
                asyncio.run(script.main("ws://127.0.0.1:1", "code", clips, out))
            self.assertIn("he-00.json", str(raised.exception))

    def test_only_reports_for_the_chosen_clips_count(self):
        with tempfile.TemporaryDirectory() as tmp:
            out = Path(tmp)
            (out / "he-01.wav.json").write_text("{}", encoding="utf-8")
            (out / "other.json").write_text("{}", encoding="utf-8")
            self.assertEqual(script.stale_reports([{"file": "he-01.wav"}, {"file": "he-02.wav"}], out), ["he-01.wav.json"])


if __name__ == "__main__":
    unittest.main()
