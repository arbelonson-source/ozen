import asyncio
import json
import logging
import os
import re
import tempfile
import unittest
from unittest import mock

import numpy as np

import test_ozen_server as T
import ozen_server as S

TABLE_PATH = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "Tests", "Fixtures", "logic",
                          "home-computer-protocol.json")
CODE = "example-code-123"


def table():
    with open(TABLE_PATH, encoding="utf-8") as f:
        return json.load(f)


class Lines(logging.Handler):
    def __init__(self):
        super().__init__()
        self.lines = []

    def emit(self, record):
        self.lines.append(record.getMessage())


def run_session(hello, messages, gpu=None, live_interval=1.0):
    made = []

    class Recorded(S.Session):
        def __init__(self, *args, **kwargs):
            super().__init__(*args, **kwargs)
            made.append(self)

    ws = hello if hasattr(hello, "recv") else T.PhoneSocket(hello, messages)
    lines = Lines()
    S.log.addHandler(lines)
    previous = S.log.level
    S.log.setLevel(logging.INFO)
    try:
        with mock.patch.object(S, "Session", Recorded), mock.patch.object(S, "WRONG_CODE_DELAY", 0), mock.patch.object(S, "wrong_code_slot", 0.0), \
                tempfile.TemporaryDirectory() as folder, mock.patch.object(S, "REPORTS_DIR", folder):
            asyncio.run(asyncio.wait_for(S.handle(ws, gpu or T.NamesGPU(), CODE, live_interval), 10))
    finally:
        S.log.removeHandler(lines)
        S.log.setLevel(previous)
    return ws, made, lines.lines


class WhatTheServerReads(unittest.TestCase):
    def test_every_hello_in_the_table_is_read_the_same_way(self):
        for case in table()["hellos"]:
            with self.subTest(case["name"]):
                ws = T.HelloSocket(case["raw"]) if "raw" in case else T.PhoneSocket(case["hello"], [json.dumps({"type": "end"})])
                expected = case["server"]
                ws, made, logged = run_session(ws, [])
                frames = [json.loads(text) for text in ws.sent]
                if expected["answer"] == "error":
                    self.assertEqual(frames, [{"type": "error", "code": expected["code"], "detail": expected["detail"]}])
                    self.assertEqual(made, [])
                    continue
                self.assertEqual(frames[0]["type"], "ready")
                session = made[0]
                self.assertEqual(session.language, expected["language"])
                self.assertEqual(session.vocabulary, expected["vocabulary"])
                self.assertEqual(session.beam, expected["beam"])
                line = next(line for line in logged if "session from" in line)
                found = re.search(r": (\S+), (.*), beam \S+$", line)
                self.assertEqual(found.group(1), expected["purpose"])
                self.assertEqual("" if found.group(2) == "unknown app" else found.group(2), expected["client"])

    def test_every_frame_after_ready_is_read_the_same_way(self):
        for case in table()["sessionMessages"]:
            with self.subTest(case["name"]):
                hello = {"type": "hello", "token": CODE, "vocabulary": ["Noa"]}
                message = case["raw"] if "raw" in case else json.dumps(case["message"])
                ws, made, _ = run_session(hello, [message, json.dumps({"type": "end"})])
                self.assertEqual(made[0].vocabulary, case["vocabulary"])
                self.assertEqual([json.loads(text)["type"] for text in ws.sent], ["ready"])

    def test_every_chunk_of_audio_is_decoded_the_same_way(self):
        for case in table()["audio"]:
            with self.subTest(case["name"]):
                decoded = S.Session.decode(None, bytes.fromhex(case["bytes"]))
                self.assertEqual(decoded.dtype, np.float32)
                np.testing.assert_allclose(decoded, np.array(case["serverFloats"], dtype=np.float32), atol=1e-7)


class WhatTheServerSends(unittest.TestCase):
    def frames_for(self, scenario):
        kind = scenario["kind"]
        hello = {"type": "hello", "token": CODE}
        if kind == "ready":
            with mock.patch.object(S, "SERVER_RELEASE", scenario["release"]):
                return [json.loads(S.ready_frame(scenario["model"]))]
        if kind == "wrongCode":
            return [json.loads(text) for text in run_session(T.HelloSocket(json.dumps({**hello, "token": "wrong-code-000"})), [])[0].sent]
        if kind == "badHello":
            return [json.loads(text) for text in run_session(T.HelloSocket("not json"), [])[0].sent]
        if kind == "unknownLanguage":
            return [json.loads(text) for text in run_session({**hello, "language": "xx"}, [])[0].sent]
        if kind == "busy":
            with mock.patch.object(S, "MAX_SESSIONS", 0):
                return [json.loads(text) for text in run_session(hello, [])[0].sent]
        if kind == "failed":
            ws = T.PhoneSocket(hello, [])
            asyncio.run(S.close_failed(ws, scenario["code"]))
            return [json.loads(text) for text in ws.sent]
        if kind == "reportSaved":
            with mock.patch.object(S, "save_report", return_value=scenario["name"]):
                ws = run_session(hello, [json.dumps({"type": "report", "text": "x"}), json.dumps({"type": "end"})])[0]
            return [json.loads(text) for text in ws.sent[1:]]
        if kind == "reportNotSaved":
            with mock.patch.object(S, "save_report", side_effect=OSError("no room")):
                ws = run_session(hello, [json.dumps({"type": "report", "text": "x"}), json.dumps({"type": "end"})])[0]
            return [json.loads(text) for text in ws.sent[1:]]
        if kind in ("skipped", "behind"):
            session = S.Session(T.Socket(), T.NamesGPU(), "he", [], 1.0)
            session.add_audio(T.pcm(scenario["waiting"], 0.3))
            session.finished = True
            logging.disable(logging.WARNING)
            try:
                asyncio.run(asyncio.wait_for(session.run(), 10))
            finally:
                logging.disable(logging.NOTSET)
            return [json.loads(text) for text in session.ws.sent if json.loads(text)["type"] == kind][:1]
        if kind == "text":
            gpu = scenario["gpu"]

            class Words(T.NamesGPU):
                async def transcribe(self, audio, language, prompt, final, hotwords=None, gate=True, beam=None):
                    await asyncio.sleep(0.01)
                    return gpu["text"], gpu["confidence"], gpu["segments"], gpu.get("voicedChunks")

            ws = run_session(hello, [*T.speech_frames(1.5), 0.6, json.dumps({"type": "end"})], Words(), 0.1)[0]
            sent = [json.loads(text) for text in ws.sent[1:]]
            sent = [frame for frame in sent if frame["type"] == "text" and frame["final"] == scenario["final"]]
            self.assertTrue(sent, "the server sent no text frame with final=%s" % scenario["final"])
            for frame in sent:
                self.assertIsInstance(frame.pop("end_s"), (int, float))
            return [sent[-1]]
        self.fail("unknown scenario %s" % kind)

    def test_every_frame_in_the_table_is_what_the_server_sends_for_its_scenario(self):
        for case in table()["serverFrames"]:
            with self.subTest(case["name"]):
                self.assertEqual(self.frames_for(case["scenario"]), [case["json"]])

    def test_the_voice_count_is_the_only_thing_an_older_phone_does_not_know_in_a_text_frame(self):
        known = {"type", "utterance", "text", "final", "confidence", "segments"}
        counts = []
        for case in table()["serverFrames"]:
            if case["scenario"]["kind"] == "text":
                frame = self.frames_for(case["scenario"])[0]
                counts.append(frame.pop("voiced_chunks", None))
                self.assertEqual(set(frame), known, case["name"])
        self.assertIn(None, counts)
        self.assertIn(0, counts)

    def test_the_version_in_ready_is_the_one_the_phones_say(self):
        self.assertEqual(S.PROTOCOL_VERSION, 1)
        for case in table()["phoneHellos"]:
            self.assertEqual(case["expected"]["version"], S.PROTOCOL_VERSION)


if __name__ == "__main__":
    unittest.main()
