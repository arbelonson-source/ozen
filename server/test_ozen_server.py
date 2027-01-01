import asyncio
import contextlib
import errno
import gc
import json
import logging
import logging.handlers
import os
import re
import runpy
import selectors
import shlex
import shutil
import socket
import subprocess
import sys
import tempfile
import threading
import time
import types
import unittest
import weakref
from pathlib import Path
from unittest import mock

import numpy as np

fake = types.ModuleType("faster_whisper")
fake.WhisperModel = object
fake_utils = types.ModuleType("faster_whisper.utils")
fake_utils.download_model = lambda name, **kw: name
fake_vad = types.ModuleType("faster_whisper.vad")
fake_vad.VadOptions = lambda **kw: kw
fake_vad.get_speech_timestamps = lambda *a, **kw: []
sys.modules.setdefault("faster_whisper", fake)
sys.modules.setdefault("faster_whisper.vad", fake_vad)
sys.modules.setdefault("faster_whisper.utils", fake_utils)
sys.modules.setdefault("websockets", types.ModuleType("websockets"))
if not hasattr(sys.modules["websockets"], "ConnectionClosed"):
    sys.modules["websockets"].ConnectionClosed = type("ConnectionClosed", (Exception,), {})
sys.modules.setdefault("onnxruntime", types.ModuleType("onnxruntime"))

import enhance as E
import ozen_server as S
import start_options


class Model:
    def __init__(self):
        self.beams = []
        self.calls = []

    def transcribe(self, audio, **kw):
        self.beams.append(kw["beam_size"])
        self.calls.append(kw)
        return [], None


SERVER_DIR = os.path.dirname(os.path.abspath(__file__))


def setUpModule():
    real = S.link_status.record_problem

    def keep_out_of_the_source_folder(folder, *rest):
        if os.path.abspath(folder) != SERVER_DIR:
            real(folder, *rest)

    patcher = mock.patch.object(S.link_status, "record_problem", keep_out_of_the_source_folder)
    patcher.start()
    unittest.addModuleCleanup(patcher.stop)


class SetupOptions(unittest.TestCase):
    def test_installer_defaults_do_not_override_a_later_install(self):
        for name, line in [
            ("run.cmd", r'"C:\ozen\python.exe" "C:\ozen\ozen_server.py" --final-model ivrit-ai/whisper-large-v3-ct2 '
                        r'--log-file "C:\ozen\server.log" >> "C:\ozen\server.err" 2>&1'),
            ("run.cmd", r'python ozen_server.py --final-model ivrit-ai/whisper-large-v3-ct2 >> server.log 2>&1'),
            ("run.sh", 'exec venv/bin/python ozen_server.py --device cpu --compute-type int8 "$@"'),
            ("run.sh", 'venv/bin/python ozen_server.py --device cpu --compute-type int8 "$@" || status=$?'),
        ]:
            with self.subTest(line=line), tempfile.TemporaryDirectory() as folder:
                launcher = Path(folder) / name
                launcher.write_text(line)
                start_options.migrate(launcher)
                self.assertEqual((Path(folder) / "options.txt").read_text(), "")

    def test_an_option_added_before_the_installer_default_is_kept_alone(self):
        for line in [
            r'"C:\ozen\python.exe" "C:\ozen\ozen_server.py" --host 127.0.0.1 --final-model ivrit-ai/whisper-large-v3-ct2 '
            r'--log-file "C:\ozen\server.log" >> "C:\ozen\server.err" 2>&1',
            r'python ozen_server.py --final-model ivrit-ai/whisper-large-v3-ct2 --host 127.0.0.1 >> server.log 2>&1',
        ]:
            with self.subTest(line=line), tempfile.TemporaryDirectory() as folder, contextlib.chdir(folder):
                Path("run.cmd").write_text(line)
                start_options.migrate(Path("run.cmd"))
                options = S.parse_args(["@options.txt"])
                self.assertEqual((options.host, options.final_model), ("127.0.0.1", S.parse_args([]).final_model))

    def test_service_percent_is_literal_after_migration(self):
        with tempfile.TemporaryDirectory() as folder, contextlib.chdir(folder):
            unit = Path("ozen-server.service")
            unit.write_text('ExecStart=run.sh --final-model "100%% ready"')
            start_options.migrate(Path("run.sh"), unit)
            self.assertEqual(S.parse_args(["@options.txt"]).final_model, "100% ready")

    def test_options_keep_unquoted_backslashes(self):
        with tempfile.TemporaryDirectory() as folder, contextlib.chdir(folder):
            Path("options.txt").write_text(r"--final-model C:\models\large")
            self.assertEqual(S.parse_args(["@options.txt"]).final_model, r"C:\models\large")

    def test_migrated_values_round_trip(self):
        for value in ["two words", "it's here", 'ends in "', "ends in \\", 'both\' " and \\']:
            with self.subTest(value=value), tempfile.TemporaryDirectory() as folder, contextlib.chdir(folder):
                launcher = Path("run.sh")
                launcher.write_text('venv/bin/python ozen_server.py --final-model ' + shlex.quote(value) + ' "$@"')
                start_options.migrate(launcher)
                self.assertEqual(S.parse_args(["@options.txt"]).final_model, value)

    def test_windows_update_keeps_options_on_both_sides_of_the_log_setting(self):
        with tempfile.TemporaryDirectory() as folder:
            home = Path(folder)
            launcher = home / "run.cmd"
            launcher.write_text(
                r'@echo off' + "\n" +
                r'"C:\Ozen Home\venv\Scripts\python.exe" "C:\Ozen Home\ozen_server.py" '
                r'--host 127.0.0.1 --log-file "C:\Ozen Home\server.log" '
                r'--final-model "C:\my models\large" >> "C:\Ozen Home\server.err" 2>&1' + "\n"
            )
            command = [sys.executable, os.path.join(SERVER_DIR, "start_options.py"), str(launcher)]
            subprocess.run(command, check=True)
            with contextlib.chdir(home):
                args = S.parse_args(["@options.txt"])
                self.assertEqual(args.host, "127.0.0.1")
                self.assertEqual(args.final_model, r"C:\my models\large")
                self.assertEqual(args.log_file, "")
                options = home / "options.txt"
                options.write_text('--host 127.0.0.1\n--final-model "new choice"\n')
                before = options.read_bytes()
                subprocess.run(command, check=True)
                self.assertEqual(options.read_bytes(), before)
                args = S.parse_args(["--final-model", "default", "@options.txt"])
                self.assertEqual(args.final_model, "new choice")
                self.assertEqual(S.parse_args(["@options.txt", "--final-model", "once"]).final_model, "once")


class Beam(unittest.TestCase):
    def test_only_a_sensible_beam_from_the_phone_counts(self):
        self.assertEqual(S.requested_beam(1), 1)
        self.assertEqual(S.requested_beam(2), 2)
        self.assertEqual(S.requested_beam(10), 10)
        for junk in (None, 0, 11, -1, "3", 2.5, True):
            self.assertIsNone(S.requested_beam(junk), junk)

    def test_finished_lines_use_the_phones_beam_and_live_passes_stay_greedy(self):
        t = S.Transcriber.__new__(S.Transcriber)
        t.model = t.final_model = Model()
        t.beam, t.context, t.speech_gate = 5, 0, 0.0
        audio = np.zeros(1600, dtype=np.float32)
        t._run(audio, "he", None, True, beam=2)
        t._run(audio, "he", None, True)
        t._run(audio, "he", None, False, beam=2)
        self.assertEqual(t.model.beams, [2, 5, 1])

    def test_the_names_reach_the_model_as_the_prompt_and_as_hotwords(self):
        t = S.Transcriber.__new__(S.Transcriber)
        t.model = t.final_model = Model()
        t.beam, t.context, t.speech_gate = 5, 0, 0.0
        audio = np.zeros(1600, dtype=np.float32)
        t._run(audio, "he", "Noa, Itai.", True, hotwords="Noa, Itai")
        t._run(audio, "he", "", False, hotwords="")
        named, unnamed = t.model.calls
        self.assertEqual((named["initial_prompt"], named["hotwords"]), ("Noa, Itai.", "Noa, Itai"))
        self.assertEqual((unnamed["initial_prompt"], unnamed["hotwords"]), (None, None))

    def test_whisper_decodes_as_measured(self):
        # Each of these was chosen on the benches. faster-whisper's own
        # defaults differ for most: its VAD cuts quiet speech the server's
        # gate already judged, conditioning on the line before brings back
        # repeated phrases, and timestamps change what the model writes.
        t = S.Transcriber.__new__(S.Transcriber)
        t.model = t.final_model = Model()
        t.beam, t.context, t.speech_gate = 5, 0, 0.0
        audio = np.zeros(1600, dtype=np.float32)
        t._run(audio, "he", None, True)
        t._run(audio, "he", None, False)
        common = dict(language="he", task="transcribe", condition_on_previous_text=False, without_timestamps=True,
                      vad_filter=False, compression_ratio_threshold=2.4, log_prob_threshold=-1.0,
                      no_speech_threshold=0.6)
        final, live = t.model.calls
        self.assertEqual({k: final[k] for k in common}, common)
        self.assertEqual({k: live[k] for k in common}, common)
        self.assertEqual((final["temperature"], live["temperature"]), ([0.0, 0.2, 0.4], 0.0))


def voice(*stretches):
    """Silero's answer for a line: voice over these (start, seconds)."""
    stamps = [{"start": int(start * S.RATE), "end": int((start + seconds) * S.RATE)} for start, seconds in stretches]
    return mock.patch.object(S, "get_speech_timestamps", return_value=stamps)


class VoiceGate(unittest.TestCase):
    def line(self, seconds):
        return np.zeros(int(seconds * S.RATE), dtype=np.float32)

    def test_a_line_with_almost_no_voice_is_dropped(self):
        with voice():
            self.assertTrue(S.lacks_voice(self.line(10), 0.05))
        with voice((4, 0.1)):
            self.assertTrue(S.lacks_voice(self.line(10), 0.05))

    def test_a_short_sentence_that_clatter_kept_open_for_half_a_minute_is_kept(self):
        with voice((10, 0.15), (11, 0.15)):
            self.assertFalse(S.lacks_voice(self.line(30), 0.05))

    def test_a_one_word_answer_alone_on_its_line_is_kept(self):
        with voice((0.4, 0.1)):
            self.assertFalse(S.lacks_voice(self.line(1), 0.05))

    def test_a_dropped_line_never_reaches_the_model_and_a_gate_of_zero_drops_nothing(self):
        t = S.Transcriber.__new__(S.Transcriber)
        t.model = t.final_model = Model()
        t.beam, t.context = 5, 0
        with voice() as detector:
            t.speech_gate = 0.05
            self.assertEqual(t._run(self.line(2), "he", None, True), ("", None, []))
            self.assertEqual(t.model.beams, [])
            detector.reset_mock()
            t.speech_gate = 0.0
            t._run(self.line(2), "he", None, True)
            self.assertEqual(t.model.beams, [5])
            detector.assert_not_called()


class OddScores:
    def transcribe(self, audio, **kw):
        segment = types.SimpleNamespace(text=" שלום לך", no_speech_prob=float("nan"),
                                        avg_logprob=float("nan"), compression_ratio=1.2)
        silence = types.SimpleNamespace(text=" תודה", no_speech_prob=0.9,
                                        avg_logprob=float("-inf"), compression_ratio=1.0)
        return [segment, silence], None


class SameFilterAsThePhone(unittest.TestCase):
    """The server drops a pass's segments by the phone's own default limits,
    and asks the model for them too, read from the phone's source."""

    def test_the_server_drops_what_the_phones_default_filter_drops(self):
        swift = swift_source("OzenKit", "WhisperResultFilter.swift")
        no_speech, logprob, compression = (
            float(re.search(rf"{name}: Float = (-?[0-9.]+)", swift).group(1))
            for name in ("noSpeechThreshold", "logprobThreshold", "compressionRatioThreshold"))
        asked = []

        def kept(**scores):
            class Model:
                def transcribe(self, audio, **kw):
                    asked.append(kw)
                    return [types.SimpleNamespace(text=" כן", **scores)], None
            t = S.Transcriber.__new__(S.Transcriber)
            t.model = t.final_model = Model()
            t.beam, t.context, t.speech_gate = 5, 0, 0.0
            return t._run(np.zeros(1600, dtype=np.float32), "he", None, True)[0] == "כן"

        quiet, unsure = no_speech + 0.05, logprob - 0.05
        self.assertFalse(kept(no_speech_prob=quiet, avg_logprob=unsure, compression_ratio=1.0))
        self.assertTrue(kept(no_speech_prob=quiet, avg_logprob=logprob + 0.05, compression_ratio=1.0))
        self.assertTrue(kept(no_speech_prob=no_speech - 0.05, avg_logprob=unsure, compression_ratio=1.0))
        self.assertFalse(kept(no_speech_prob=0.0, avg_logprob=-0.1, compression_ratio=compression + 0.05))
        self.assertTrue(kept(no_speech_prob=0.0, avg_logprob=-0.1, compression_ratio=compression - 0.05))
        self.assertEqual({(kw["no_speech_threshold"], kw["log_prob_threshold"], kw["compression_ratio_threshold"]) for kw in asked},
                         {(no_speech, logprob, compression)})


class OddNumbers(unittest.TestCase):
    def test_a_score_json_cannot_hold_still_leaves_a_frame_the_phone_can_read(self):
        t = S.Transcriber.__new__(S.Transcriber)
        t.model = t.final_model = OddScores()
        t.beam, t.context, t.speech_gate = 5, 0, 0.0
        text, confidence, pieces = t._run(np.zeros(1600, dtype=np.float32), "he", None, True)

        def refuse(constant):
            raise ValueError(constant)

        frame = json.dumps({"text": text, "confidence": confidence, "segments": pieces}, ensure_ascii=False)
        parsed = json.loads(frame, parse_constant=refuse)
        self.assertEqual(parsed["text"], "שלום לך")
        self.assertLess(parsed["segments"][1]["logprob"], -1.0)


class MixedSegments:
    def transcribe(self, audio, **kw):
        return [
            types.SimpleNamespace(text=" שלום", no_speech_prob=0.01, avg_logprob=-0.1, compression_ratio=1.2),
            types.SimpleNamespace(text=" אחת שתיים אחת שתיים אחת שתיים אחת שתיים", no_speech_prob=0.0,
                                  avg_logprob=-0.05, compression_ratio=2.9),
            types.SimpleNamespace(text="‏ מה נשמע", no_speech_prob=0.02, avg_logprob=-0.3, compression_ratio=1.1),
            types.SimpleNamespace(text="  ", no_speech_prob=0.0, avg_logprob=-0.2, compression_ratio=1.0),
        ], None


class PassText(unittest.TestCase):
    def test_the_line_skips_a_repeated_segment_has_one_space_after_a_direction_mark_and_its_own_confidence(self):
        import math
        t = S.Transcriber.__new__(S.Transcriber)
        t.model = t.final_model = MixedSegments()
        t.beam, t.context, t.speech_gate = 5, 0, 0.0
        text, confidence, pieces = t._run(np.zeros(1600, dtype=np.float32), "he", None, True)
        self.assertEqual(text, "שלום מה נשמע")
        self.assertAlmostEqual(confidence, math.exp(-0.2), places=6)
        self.assertEqual([p["text"] for p in pieces], ["שלום", "אחת שתיים אחת שתיים אחת שתיים אחת שתיים", "מה נשמע"])
        self.assertEqual(pieces[1]["compression"], 2.9)


class BrokenGPU:
    def transcribe(self, audio, **kw):
        raise RuntimeError("CUDA error: an illegal memory access was encountered")


class NowAndThenGPU:
    """Every other pass fails, the rest finish."""

    def __init__(self):
        self.passes = 0

    def transcribe(self, audio, **kw):
        self.passes += 1
        if self.passes % 2:
            raise RuntimeError("CUDA error: out of memory")
        return iter([]), None


class ModelsFromDisk(unittest.TestCase):
    """With the internet down and the home network up, asking the Hub
    about a model already on disk took 135 s per model to give up."""

    def folder(self, *files):
        path = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, path)
        for name in files:
            open(os.path.join(path, name), "w").close()
        return path

    def test_a_downloaded_model_loads_without_asking_the_hub(self):
        complete = self.folder("model.bin", "config.json", "tokenizer.json", "vocabulary.json")
        asked = []

        def download(name, local_files_only=False):
            asked.append((name, local_files_only))
            if not local_files_only:
                raise AssertionError("asked the network")
            return complete

        with mock.patch.object(S, "download_model", download):
            self.assertEqual(S.model_path("ivrit-ai/whisper-large-v3-ct2"), complete)
        self.assertEqual(asked, [("ivrit-ai/whisper-large-v3-ct2", True)])

    def test_a_model_not_downloaded_yet_is_fetched_as_before(self):
        def download(name, local_files_only=False):
            raise LookupError("not in the cache")

        with mock.patch.object(S, "download_model", download):
            self.assertEqual(S.model_path("ivrit-ai/whisper-large-v3-ct2"), "ivrit-ai/whisper-large-v3-ct2")

    def test_a_first_download_cut_off_before_the_weights_is_fetched_again(self):
        # The Hub library hands back the folder of a download stopped part
        # way; loading it failed at every start, never finishing it.
        cut_off = self.folder("config.json", "tokenizer.json")
        with mock.patch.object(S, "download_model", lambda name, local_files_only=False: cut_off):
            self.assertEqual(S.model_path("ivrit-ai/whisper-large-v3-ct2"), "ivrit-ai/whisper-large-v3-ct2")

    def test_both_models_load_from_disk(self):
        live, final = self.folder("model.bin", "config.json", "tokenizer.json"), self.folder("model.bin", "config.json", "tokenizer.json")
        loaded = []

        class Recorder:
            def __init__(self, path, device, compute_type):
                loaded.append(path)

        with mock.patch.object(S, "download_model", lambda name, local_files_only=False: {"live": live, "final": final}[name]), \
                mock.patch.object(S, "WhisperModel", Recorder):
            S.Transcriber("live", "cuda", "int8_float16", 5, 0, final_model="final")
        self.assertEqual(loaded, [live, final])

    def test_the_phone_is_told_the_model_and_the_finished_line_model_when_there_is_one(self):
        with mock.patch.object(S, "download_model", lambda name, local_files_only=False: name), \
                mock.patch.object(S, "WhisperModel", lambda path, device, compute_type: object()):
            self.assertEqual(S.Transcriber("live", "cuda", "int8_float16", 5, 0).name, "live")
            self.assertEqual(S.Transcriber("live", "cuda", "int8_float16", 5, 0, final_model="final").name, "live + final")


class Restart(unittest.TestCase):
    def test_passes_the_voice_gate_drops_do_not_hide_a_broken_card(self):
        t = S.Transcriber.__new__(S.Transcriber)
        t.model = t.final_model = BrokenGPU()
        t.beam, t.context, t.speech_gate = 5, 0, 0.05
        t.failures, t.failures_before_exit = 0, 3
        exits = []
        speech = np.full(1600, 0.1, dtype=np.float32)
        noise = np.zeros(1600, dtype=np.float32)
        real_gate, real_exit, real_shutdown = S.lacks_voice, S.os._exit, S.logging.shutdown
        S.lacks_voice = lambda audio, gate: not audio.any()
        S.os._exit = exits.append
        S.logging.shutdown = lambda: None
        try:
            async def evening():
                t.lock = asyncio.Lock()
                for audio in (speech, noise, speech, noise, speech):
                    try:
                        await t.transcribe(audio, "he", None, True)
                    except RuntimeError:
                        pass
            asyncio.run(evening())
        finally:
            S.lacks_voice, S.os._exit, S.logging.shutdown = real_gate, real_exit, real_shutdown
        self.assertEqual(exits, [3])

    def test_a_fresh_server_restarts_after_its_third_failed_pass_in_a_row_not_before(self):
        with mock.patch.object(S, "download_model", lambda name, local_files_only=False: name), \
                mock.patch.object(S, "WhisperModel", lambda path, device, compute_type: BrokenGPU()):
            t = S.Transcriber("live", "cuda", "int8_float16", 5, 0)
        exits, after = [], []
        speech = np.full(1600, 0.1, dtype=np.float32)

        async def evening():
            for _ in range(3):
                with self.assertRaises(RuntimeError):
                    await t.transcribe(speech, "he", None, True)
                after.append(list(exits))

        with mock.patch.object(S.os, "_exit", exits.append), mock.patch.object(S.logging, "shutdown", lambda: None), \
                self.assertLogs(S.log, "CRITICAL") as logged:
            asyncio.run(evening())
        self.assertEqual(after, [[], [], [3]])
        self.assertIn("3 passes failed in a row", logged.output[0])

    def test_a_pass_that_fails_now_and_then_does_not_restart_the_server(self):
        t = S.Transcriber.__new__(S.Transcriber)
        t.model = t.final_model = NowAndThenGPU()
        t.beam, t.context, t.speech_gate = 5, 0, 0.0
        t.failures, t.failures_before_exit = 0, 3
        exits = []
        speech = np.full(1600, 0.1, dtype=np.float32)
        real_exit, real_shutdown = S.os._exit, S.logging.shutdown
        S.os._exit = exits.append
        S.logging.shutdown = lambda: None
        try:
            async def evening():
                t.lock = asyncio.Lock()
                for _ in range(6):
                    try:
                        await t.transcribe(speech, "he", None, True)
                    except RuntimeError:
                        pass
            asyncio.run(evening())
        finally:
            S.os._exit, S.logging.shutdown = real_exit, real_shutdown
        self.assertEqual(exits, [])
        self.assertEqual(t.failures, 0)
    def finished_line_card(self, final_model):
        class Live:
            def transcribe(self, audio, **kw):
                return [types.SimpleNamespace(text=" שלום לכולם", no_speech_prob=0.01, avg_logprob=-0.1,
                                              compression_ratio=1.2)], None

        t = S.Transcriber.__new__(S.Transcriber)
        t.model, t.final_model = Live(), final_model
        t.beam, t.context, t.speech_gate = 5, 0, 0.0
        t.failures, t.failures_before_exit, t.model_ran = 0, 3, False
        return t

    def test_a_finished_line_model_out_of_memory_has_its_lines_finished_by_the_live_model_without_a_restart(self):
        class FullCard:
            def transcribe(self, audio, **kw):
                raise RuntimeError("CUDA failed with error out of memory")

        t = self.finished_line_card(FullCard())
        exits, finished = [], []
        speech = np.full(1600, 0.1, dtype=np.float32)

        async def evening():
            t.lock = asyncio.Lock()
            for _ in range(5):
                await t.transcribe(speech, "he", None, False)
                finished.append((await t.transcribe(speech, "he", None, True))[0])

        with mock.patch.object(S.os, "_exit", exits.append), mock.patch.object(S.logging, "shutdown", lambda: None), \
                self.assertLogs(S.log, "WARNING") as logged:
            asyncio.run(evening())
        self.assertEqual(exits, [])
        self.assertEqual(finished, ["שלום לכולם"] * 5)
        self.assertEqual(sum("live model" in line for line in logged.output), 1, logged.output)

    def test_a_finished_line_model_that_keeps_failing_restarts_the_server_after_ten_lines(self):
        failures = []

        class FullCard:
            def transcribe(self, audio, **kw):
                failures.append(1)
                raise RuntimeError("CUDA failed with error out of memory")

        t = self.finished_line_card(FullCard())
        exits = []
        speech = np.full(1600, 0.1, dtype=np.float32)

        async def evening():
            t.lock = asyncio.Lock()
            for _ in range(12):
                await t.transcribe(speech, "he", None, False)
                await t.transcribe(speech, "he", None, True)

        with mock.patch.object(S.os, "_exit", lambda code: exits.append((code, len(failures)))), mock.patch.object(S.logging, "shutdown", lambda: None), \
                self.assertLogs(S.log):
            asyncio.run(evening())
        # The first restart comes on the tenth failing finished line, not before.
        self.assertEqual(exits[:1], [(3, 10)])

    def test_what_the_failed_finished_line_pass_held_is_let_go_before_the_live_model_runs(self):
        # On a nearly full card the failed pass's frames keep its encoder
        # output there, and the live model then fails for want of room.
        class EncoderOutput:
            pass

        held, alive_at_retry = [], []

        class FullCard:
            def transcribe(self, audio, **kw):
                output = EncoderOutput()
                held.append(weakref.ref(output))
                raise RuntimeError("CUDA failed with error out of memory")

        t = self.finished_line_card(FullCard())
        live = t.model.transcribe

        def watching(audio, **kw):
            alive_at_retry.append(held[-1]() is not None)
            return live(audio, **kw)

        t.model.transcribe = watching

        async def line():
            t.lock = asyncio.Lock()
            await t.transcribe(np.full(1600, 0.1, dtype=np.float32), "he", None, True)

        with self.assertLogs(S.log, "WARNING"):
            asyncio.run(line())
        self.assertEqual(alive_at_retry, [False])

    def test_a_finished_line_model_that_works_again_finishes_the_next_line_itself(self):
        class FullOnce:
            passes = 0

            def transcribe(self, audio, **kw):
                self.passes += 1
                if self.passes == 1:
                    raise RuntimeError("CUDA failed with error out of memory")
                return [types.SimpleNamespace(text=" שלום לכולם וגם לך", no_speech_prob=0.01, avg_logprob=-0.1,
                                              compression_ratio=1.2)], None

        t = self.finished_line_card(FullOnce())
        speech = np.full(1600, 0.1, dtype=np.float32)

        async def evening():
            t.lock = asyncio.Lock()
            return [(await t.transcribe(speech, "he", None, True))[0] for _ in range(2)]

        with self.assertLogs(S.log, "INFO") as logged:
            finished = asyncio.run(evening())
        self.assertEqual(finished, ["שלום לכולם", "שלום לכולם וגם לך"])
        self.assertTrue(any("works again" in line for line in logged.output), logged.output)

    def test_a_card_that_fails_the_live_model_too_still_restarts_after_three_lines(self):
        t = self.finished_line_card(BrokenGPU())
        t.model = BrokenGPU()
        exits, after = [], []
        speech = np.full(1600, 0.1, dtype=np.float32)

        async def evening():
            t.lock = asyncio.Lock()
            for _ in range(3):
                with self.assertRaises(RuntimeError):
                    await t.transcribe(speech, "he", None, True)
                after.append(list(exits))

        with mock.patch.object(S.os, "_exit", exits.append), mock.patch.object(S.logging, "shutdown", lambda: None), \
                self.assertLogs(S.log, "WARNING"):
            asyncio.run(evening())
        self.assertEqual(after, [[], [], [3]])

    def test_the_warm_up_still_fails_when_the_finished_line_model_does_not_fit_so_a_smaller_load_is_tried(self):
        class FullCard:
            def transcribe(self, audio, **kw):
                raise RuntimeError("CUDA failed with error out of memory")

        t = self.finished_line_card(FullCard())

        async def warm():
            t.lock = asyncio.Lock()
            await t.transcribe(np.zeros(S.RATE, dtype=np.float32), "he", None, True, gate=False, fall_back=False)

        with self.assertRaises(RuntimeError):
            asyncio.run(warm())
        with open(S.__file__, encoding="utf-8") as f:
            source = f.read()
        start = source.index("    async def load(compute_type):")
        warm_up = source[start:source.index("return transcriber", start)]
        self.assertIn('"he", None, True, gate=False, fall_back=False)', warm_up)


class HungUpMidPass(unittest.TestCase):
    def test_a_phone_that_hangs_up_mid_pass_does_not_let_the_next_pass_share_the_card(self):
        t = S.Transcriber.__new__(S.Transcriber)
        t.speech_gate, t.beam, t.context = 0.0, 5, False
        t.failures, t.failures_before_exit, t.model_ran = 0, 3, False
        release = threading.Event()
        guard = threading.Lock()
        state = {"running": 0, "peak": 0}

        def run(*args):
            with guard:
                state["running"] += 1
                state["peak"] = max(state["peak"], state["running"])
            release.wait(2)
            with guard:
                state["running"] -= 1
            return "", None, []

        t._run = run
        audio = np.zeros(1600, dtype=np.float32)

        async def scenario():
            t.lock = asyncio.Lock()
            first = asyncio.create_task(t.transcribe(audio, "he", None, True))
            await asyncio.sleep(0.1)
            first.cancel()
            await asyncio.sleep(0.05)
            second = asyncio.create_task(t.transcribe(audio, "he", None, True))
            await asyncio.sleep(0.2)
            release.set()
            await second
            with self.assertRaises(asyncio.CancelledError):
                await first

        asyncio.run(scenario())
        self.assertEqual(state["peak"], 1, "two passes were on the card at once")


def warm_the_shared_threads():
    pool_size = min(32, (os.cpu_count() or 1) + 4)
    threads = min(8, pool_size)
    together = threading.Barrier(threads, timeout=10)
    return asyncio.gather(*(asyncio.to_thread(together.wait) for _ in range(threads)))


class SoakScriptPorts(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        import importlib.util
        path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "scripts", "server-soak.py")
        spec = importlib.util.spec_from_file_location("server_soak", path)
        soak = importlib.util.module_from_spec(spec)
        with mock.patch.dict(sys.modules, {"soundfile": mock.MagicMock()}):
            spec.loader.exec_module(soak)
        cls.soak = soak

    def test_two_ports_asked_for_together_are_never_the_same(self):
        for _ in range(200):
            ports = self.soak.free_ports(2)
            self.assertEqual(len(set(ports)), 2)

    def row(self, first=1, second=1, live=1, rss=200):
        samples = [dict(at=t, rss_mb=rss, threads=3, files=7, sockets=2, cpu_seconds=t) for t in (0, 10)]
        phones = []
        for name, lag in (("one", first), ("two", second)):
            phone = self.soak.Phone(name, "", None, 0)
            if lag is not None:
                phone.finals.append((5, lag))
                phone.live.append((4, live))
            phones.append(phone)
        return self.soak.interval_row(0, 60, samples, phones)

    def test_two_timely_phones_after_warmup(self):
        self.assertEqual(self.soak.verdict([self.row(None, None)] + [self.row()] * 3), [])

    def test_one_phone_stops_for_an_interval(self):
        for name, silent in (("one", self.row(None, 1)), ("two", self.row(1, None))):
            problems = self.soak.verdict([self.row(), self.row(), silent, self.row()])
            self.assertIn(f"phone {name}: captions stopped for a whole interval", problems)

    def test_steady_delay_of_finished_lines(self):
        self.assertTrue(self.soak.verdict([self.row(75, 75)] * 4))

    def test_one_phone_lags_while_the_other_keeps_up(self):
        problems = self.soak.verdict([self.row(1, 75)] * 4)
        self.assertEqual(len(problems), 1)
        self.assertIn("phone two", problems[0])

    def test_steady_delay_of_live_words(self):
        self.assertTrue(self.soak.verdict([self.row(live=75)] * 4))

    def test_memory_and_delay_growth_still_fail(self):
        for late in (self.row(rss=300), self.row(2, 2), self.row(live=2)):
            self.assertTrue(self.soak.verdict([self.row()] * 3 + [late]))


class ThreadsThatKeepMemory(unittest.TestCase):
    def test_passes_stay_on_the_same_two_threads_however_many_the_server_has_used(self):
        t = S.Transcriber.__new__(S.Transcriber)
        t.speech_gate, t.beam, t.context = 0.0, 5, False
        t.failures, t.failures_before_exit, t.model_ran = 0, 3, False
        ran_on = set()

        def run(*args):
            ran_on.add(threading.get_ident())
            return "", None, []

        t._run = run

        async def scenario():
            t.lock = asyncio.Lock()
            await warm_the_shared_threads()
            for _ in range(40):
                await t.transcribe(np.zeros(1600, dtype=np.float32), "he", None, True)

        asyncio.run(scenario())
        self.assertLessEqual(len(ran_on), 2, "each new thread keeps memory of its own")

    def test_the_line_end_voice_check_stays_on_one_thread(self):
        ran_on = set()

        def stamps(audio):
            ran_on.add(threading.get_ident())
            return []

        async def scenario():
            session = S.Session(None, SlowGPU(0), "he", [], 0.3)
            session.buf = np.zeros(S.RATE, dtype=np.float32)
            session.detector_speech_end = S.RATE
            await warm_the_shared_threads()
            for _ in range(40):
                await session.quiet_voice_end(S.RATE // 2)

        with mock.patch.object(S, "speech_stamps", stamps):
            asyncio.run(scenario())
        self.assertEqual(len(ran_on), 1, "each new thread keeps memory of its own")


class StuckPass(unittest.TestCase):
    def machine(self, run, floor=0.2, factor=1.0):
        t = S.Transcriber.__new__(S.Transcriber)
        t.speech_gate, t.beam, t.context = 0.0, 5, False
        t.failures, t.failures_before_exit, t.model_ran = 0, 3, False
        t.pass_floor_seconds, t.pass_audio_factor = floor, factor
        t.warmed = frozenset({True, False})
        folder = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, folder, True)
        t.hang_marker = os.path.join(folder, "last-hang-restart")
        t.exits = []
        t.restart_process = lambda: t.exits.append(3)
        t._run = run
        return t

    def ask(self, t, audio, release=None):
        async def scenario():
            t.lock = asyncio.Lock()
            task = asyncio.ensure_future(t.transcribe(audio, "he", None, True))
            try:
                return await asyncio.wait_for(asyncio.shield(task), 3)
            finally:
                if release:
                    release.set()
                await asyncio.wait({task})
        return asyncio.run(scenario())

    def test_a_pass_that_hangs_past_the_limit_restarts_the_server_once(self):
        release = threading.Event()
        t = self.machine(lambda *a: (release.wait(1.5), ("", None, []))[1])
        with self.assertLogs(S.log, "CRITICAL"):
            self.ask(t, np.zeros(1600, dtype=np.float32), release)
        self.assertEqual(t.exits, [3])

    def test_a_phone_hanging_up_during_a_stuck_pass_still_restarts_the_server(self):
        release = threading.Event()
        t = self.machine(lambda *a: (release.wait(1.5), ("", None, []))[1])

        async def scenario():
            t.lock = asyncio.Lock()
            task = asyncio.ensure_future(t.transcribe(np.zeros(1600, dtype=np.float32), "he", None, True))
            await asyncio.sleep(0.05)
            task.cancel()
            try:
                with self.assertRaises(asyncio.CancelledError):
                    await asyncio.wait_for(task, 3)
            finally:
                release.set()

        with self.assertLogs(S.log, "CRITICAL"):
            asyncio.run(scenario())
        self.assertEqual(t.exits, [3])

    def test_a_normal_pass_under_the_limit_does_not_restart_the_server(self):
        t = self.machine(lambda *a: ("hello", None, []))
        self.assertEqual(self.ask(t, np.zeros(1600, dtype=np.float32))[0], "hello")
        self.assertEqual(t.exits, [])

    def test_a_slow_pass_on_long_audio_within_its_allowance_does_not_restart_the_server(self):
        def slow(*a):
            time.sleep(0.5)
            return "long", None, []
        t = self.machine(slow, floor=0.1, factor=0.5)
        self.assertEqual(self.ask(t, np.zeros(S.RATE * 4, dtype=np.float32))[0], "long")
        self.assertEqual(t.exits, [])

    def test_a_finished_line_with_three_slow_attempts_is_not_restarted(self):
        def three_attempts(*a):
            time.sleep(0.5)
            return "slow but working", None, []
        t = self.machine(three_attempts, floor=0.2, factor=0.0)
        self.assertEqual(self.ask(t, np.zeros(1600, dtype=np.float32))[0], "slow but working")
        self.assertEqual(t.exits, [])

    def test_a_live_pass_gets_one_attempt_of_allowance_not_three(self):
        t = self.machine(lambda *a: ("", None, []), floor=60.0, factor=4.0)
        self.assertEqual(t.pass_allowance(1, True), 180.0)
        self.assertEqual(t.pass_allowance(1, False), 60.0)
        self.assertEqual(t.pass_allowance(30, True), 360.0)

    def test_a_processor_gets_thirty_times_the_audio_per_attempt(self):
        t = self.machine(lambda *a: ("", None, []), floor=60.0, factor=4.0)
        t.device = "cpu"
        t.cpu_pass_audio_factor = 30.0
        self.assertEqual(t.pass_allowance(30, True), 3 * 900.0)
        self.assertEqual(t.pass_allowance(30, False), 900.0)
        t.device = "cuda"
        self.assertEqual(t.pass_allowance(30, True), 360.0)

    def test_an_automatic_or_numbered_device_is_judged_by_whether_it_is_a_graphics_card(self):
        t = self.machine(lambda *a: ("", None, []), floor=60.0, factor=4.0)
        t.cpu_pass_audio_factor = 30.0
        for device, expected in (("auto", 900.0), ("cpu", 900.0), ("cuda", 120.0), ("cuda:1", 120.0)):
            t.device = device
            self.assertEqual(t.pass_allowance(30, False), expected, device)

    def test_the_first_pass_of_each_kind_is_not_cut_by_the_short_floor(self):
        def ran(*a):
            t.model_ran = True
            return "", None, []
        t = self.machine(ran)
        t.warmed = frozenset()
        self.assertEqual(t.pass_allowance(1, False), 600.0)
        self.assertEqual(t.pass_allowance(1, True), 1800.0)
        self.ask(t, np.zeros(1600, dtype=np.float32))
        self.assertEqual(t.warmed, frozenset({True}))
        self.assertEqual(t.pass_allowance(1, False), 600.0)

    def test_a_phone_hanging_up_during_a_second_hang_still_ends_cancelled(self):
        release = threading.Event()
        t = self.machine(lambda *a: (release.wait(1.5), ("", None, []))[1])
        with open(t.hang_marker, "w") as marker:
            marker.write(str(time.time() - 120))

        async def scenario():
            t.lock = asyncio.Lock()
            task = asyncio.ensure_future(t.transcribe(np.zeros(1600, dtype=np.float32), "he", None, True))
            await asyncio.sleep(0.05)
            task.cancel()
            try:
                with self.assertRaises(asyncio.CancelledError):
                    await asyncio.wait_for(task, 3)
            finally:
                release.set()

        with self.assertLogs(S.log, "CRITICAL"):
            asyncio.run(scenario())
        self.assertEqual(t.exits, [])

    def test_a_pass_the_voice_gate_dropped_does_not_count_as_the_first_pass(self):
        t = self.machine(lambda *a: ("", None, []))
        t.warmed = frozenset()
        self.ask(t, np.zeros(1600, dtype=np.float32))
        self.assertEqual(t.warmed, frozenset())
        self.assertEqual(t.pass_allowance(1, True), 1800.0)

    def test_a_hang_writes_the_time_so_the_next_hang_can_tell(self):
        release = threading.Event()
        t = self.machine(lambda *a: (release.wait(1.5), ("", None, []))[1])
        with self.assertLogs(S.log, "CRITICAL"):
            self.ask(t, np.zeros(1600, dtype=np.float32), release)
        self.assertLess(abs(time.time() - float(open(t.hang_marker).read())), 5)

    def test_the_notice_for_a_second_hang_does_not_claim_a_restart(self):
        release = threading.Event()
        t = self.machine(lambda *a: (release.wait(1.5), ("", None, []))[1])
        with open(t.hang_marker, "w") as marker:
            marker.write(str(time.time() - 120))
        folder = os.path.dirname(t.hang_marker)
        S.watch_problems(folder)
        self.addCleanup(S.watch_problems, "")
        with self.assertRaises(S.PassTooSlow):
            self.ask(t, np.zeros(1600, dtype=np.float32), release)
        self.assertEqual(t.exits, [])
        text = S.link_status.read_text(folder, "last-problem.txt", 1)
        self.assertNotIn("restarted itself", text)
        self.assertIn("took too long", text)

    def test_a_second_hang_within_ten_minutes_fails_the_pass_instead_of_restarting(self):
        release = threading.Event()
        t = self.machine(lambda *a: (release.wait(1.5), ("", None, []))[1])
        with open(t.hang_marker, "w") as marker:
            marker.write(str(time.time() - 120))
        with self.assertLogs(S.log, "CRITICAL") as logged, self.assertRaises(S.PassTooSlow):
            self.ask(t, np.zeros(1600, dtype=np.float32), release)
        self.assertEqual(t.exits, [])
        self.assertEqual(t.failures, 0)
        self.assertIn("NOT restarting", logged.output[0])

    def test_a_hang_over_ten_minutes_after_the_last_restart_restarts_again(self):
        release = threading.Event()
        t = self.machine(lambda *a: (release.wait(1.5), ("", None, []))[1])
        with open(t.hang_marker, "w") as marker:
            marker.write(str(time.time() - 700))
        with self.assertLogs(S.log, "CRITICAL"):
            self.ask(t, np.zeros(1600, dtype=np.float32), release)
        self.assertEqual(t.exits, [3])

    def test_an_unreadable_marker_does_not_stop_a_restart(self):
        release = threading.Event()
        t = self.machine(lambda *a: (release.wait(1.5), ("", None, []))[1])
        with open(t.hang_marker, "w") as marker:
            marker.write("not a time")
        with self.assertLogs(S.log, "CRITICAL"):
            self.ask(t, np.zeros(1600, dtype=np.float32), release)
        self.assertEqual(t.exits, [3])

    def stuck_machine(self, release, entered):
        guard = threading.Lock()
        def run(*a):
            with guard:
                entered["now"] += 1
                entered["peak"] = max(entered["peak"], entered["now"])
            try:
                if entered["calls"] == 0:
                    entered["calls"] = 1
                    release.wait(2)
                return "ok", None, []
            finally:
                with guard:
                    entered["now"] -= 1
        t = self.machine(run, floor=0.1, factor=0.0)
        with open(t.hang_marker, "w") as marker:
            marker.write(str(time.time()))
        return t

    def test_while_a_pass_is_stuck_later_passes_fail_fast_and_never_enter_the_model(self):
        release = threading.Event()
        entered = {"now": 0, "peak": 0, "calls": 0}
        t = self.stuck_machine(release, entered)
        audio = np.zeros(1600, dtype=np.float32)

        async def scenario():
            t.lock = asyncio.Lock()
            with self.assertRaises(S.PassTooSlow):
                await t.transcribe(audio, "he", None, True)
            for _ in range(3):
                with self.assertRaises(S.PassTooSlow):
                    await asyncio.wait_for(t.transcribe(audio, "he", None, False), 0.2)
            release.set()
            await asyncio.sleep(0.2)
            return await t.transcribe(audio, "he", None, True)

        with self.assertLogs(S.log, "CRITICAL"):
            self.assertEqual(asyncio.run(scenario())[0], "ok")
        self.assertEqual(entered["peak"], 1)
        self.assertEqual(entered["calls"], 1)
        self.assertEqual(t.exits, [])

    def test_a_pass_waiting_for_the_lock_when_another_gets_stuck_fails_instead_of_running(self):
        release = threading.Event()
        entered = {"now": 0, "peak": 0, "calls": 0}
        t = self.stuck_machine(release, entered)
        audio = np.zeros(1600, dtype=np.float32)

        async def scenario():
            t.lock = asyncio.Lock()
            first = asyncio.ensure_future(t.transcribe(audio, "he", None, True))
            await asyncio.sleep(0.05)
            second = asyncio.ensure_future(t.transcribe(audio, "he", None, True))
            results = await asyncio.gather(first, second, return_exceptions=True)
            release.set()
            return results

        with self.assertLogs(S.log, "CRITICAL"):
            results = asyncio.run(scenario())
        self.assertTrue(all(isinstance(r, S.PassTooSlow) for r in results))
        self.assertEqual(entered["peak"], 1)

    def test_a_pass_still_stuck_after_the_pause_restarts_the_server(self):
        release = threading.Event()
        entered = {"now": 0, "peak": 0, "calls": 0}
        t = self.stuck_machine(release, entered)
        t.restart_pause_seconds = 0.6
        audio = np.zeros(1600, dtype=np.float32)

        async def scenario():
            t.lock = asyncio.Lock()
            with self.assertRaises(S.PassTooSlow):
                await t.transcribe(audio, "he", None, True)
            before = list(t.exits)
            await asyncio.sleep(0.6)
            release.set()
            return before

        with self.assertLogs(S.log, "CRITICAL"):
            before = asyncio.run(scenario())
        self.assertEqual(before, [])
        self.assertEqual(t.exits, [3])

    def test_a_pass_that_finishes_before_the_pause_ends_does_not_restart_the_server(self):
        release = threading.Event()
        entered = {"now": 0, "peak": 0, "calls": 0}
        t = self.stuck_machine(release, entered)
        t.restart_pause_seconds = 0.6
        audio = np.zeros(1600, dtype=np.float32)

        async def scenario():
            t.lock = asyncio.Lock()
            with self.assertRaises(S.PassTooSlow):
                await t.transcribe(audio, "he", None, True)
            release.set()
            await asyncio.sleep(0.8)

        with self.assertLogs(S.log, "CRITICAL"):
            asyncio.run(scenario())
        self.assertEqual(t.exits, [])

    def test_a_marker_from_the_future_counts_as_recent_only_within_one_pause(self):
        t = self.machine(lambda *a: ("", None, []))
        for ahead, expected in ((100, True), (-100, True), (700, False), (-700, False)):
            with open(t.hang_marker, "w") as marker:
                marker.write(str(time.time() + ahead))
            self.assertEqual(t.restarted_for_a_hang_lately(), expected, ahead)

    def test_the_real_restart_exits_with_code_3(self):
        t = S.Transcriber.__new__(S.Transcriber)
        exits = []
        with mock.patch.object(S.os, "_exit", exits.append), mock.patch.object(S.logging, "shutdown", lambda: None):
            t.restart_process()
        self.assertEqual(exits, [3])


class PassResult(unittest.TestCase):
    def test_the_words_the_model_wrote_come_back_from_a_pass(self):
        class OneLine:
            def transcribe(self, audio, **kw):
                line = types.SimpleNamespace(text=" the doctor comes at ten", no_speech_prob=0.01,
                                             avg_logprob=-0.1, compression_ratio=1.2)
                return [line], None

        t = S.Transcriber.__new__(S.Transcriber)
        t.model = t.final_model = OneLine()
        t.beam, t.context, t.speech_gate = 5, 0, 0.0
        t.failures, t.failures_before_exit, t.model_ran = 0, 3, False

        async def ask():
            t.lock = asyncio.Lock()
            return await t.transcribe(np.zeros(1600, dtype=np.float32), "he", None, True)

        text, confidence, pieces = asyncio.run(ask())
        self.assertEqual(text, "the doctor comes at ten")
        self.assertAlmostEqual(confidence, float(np.exp(-0.1)))
        self.assertEqual([piece["text"] for piece in pieces], ["the doctor comes at ten"])


class SlowGPU:
    """Stands in for the Transcriber: each pass takes a while, as on a GPU."""
    context = False

    def __init__(self, live_seconds):
        self.live_seconds = live_seconds
        self.passes = []

    async def transcribe(self, audio, language, prompt, final, hotwords=None, gate=True, beam=None):
        self.passes.append((time.monotonic(), final))
        await asyncio.sleep(0.05 if final else self.live_seconds)
        return ("שלום" if final else "של"), 0.9, []


class Socket:
    def __init__(self):
        self.sent = []

    async def send(self, text):
        self.sent.append(text)


def pcm(seconds, level):
    n = int(seconds * S.RATE)
    wave = level * np.sin(np.arange(n) * 2 * np.pi * 300 / S.RATE)
    return (wave * 32767).astype("<i2").tobytes()


class PauseEnd(unittest.TestCase):
    def play(self):
        gpu = SlowGPU(live_seconds=0.25)
        session = S.Session(Socket(), gpu, "he", [], live_interval=0.3)

        async def feed():
            worker = asyncio.create_task(session.run())
            for seconds, level in ((0.6, 0.0005), (1.5, 0.3), (1.6, 0.0005)):
                chunk = pcm(seconds, level)
                step = int(0.1 * S.RATE) * 2
                for i in range(0, len(chunk), step):
                    session.add_audio(chunk[i:i + step])
                    await asyncio.sleep(0.1)
            session.finished = True
            session.changed.set()
            await asyncio.wait_for(worker, 5)

        asyncio.run(feed())
        return gpu, session

    def test_no_live_pass_reads_only_silence_and_the_final_starts_at_the_pause(self):
        gpu, session = self.play()
        finals = [t for t, final in gpu.passes if final]
        self.assertEqual(len(finals), 1)
        speech_over = [t for t, final in gpu.passes if not final]
        # One live pass may read the last words; none may only reread them.
        after_last_words = [t for t in speech_over if t > finals[0] - 0.7]
        self.assertLessEqual(len(after_last_words), 1, gpu.passes)
        self.assertLess(session.final_lag_seconds[0], 0.15, session.final_lag_seconds)
        # 0.6 s of quiet, 1.5 s of speech and the 0.3 s pad after it.
        final_end = [json.loads(m)["end_s"] for m in session.ws.sent if json.loads(m)["final"]]
        self.assertEqual(len(final_end), 1, final_end)
        self.assertAlmostEqual(final_end[0], 2.4, delta=0.06)


class PreviousLine(unittest.TestCase):
    def test_the_line_before_goes_into_the_prompt_only_when_the_server_keeps_context(self):
        session = S.Session(Socket(), SlowGPU(live_seconds=0.01), "he", [], live_interval=0.3)
        session.previous_text = "the line before"
        self.assertIsNone(session.prompt())
        session.t.context = True
        self.assertEqual(session.prompt(), "the line before")


class SlowFinalGPU(SlowGPU):
    """Finished passes take half a second, live ones a moment."""

    async def transcribe(self, audio, language, prompt, final, hotwords=None, gate=True, beam=None):
        self.passes.append((len(audio), final))
        await asyncio.sleep(0.5 if final else 0.01)
        return ("שלום" if final else "של"), 0.9, []


class StopWithALineWaiting(unittest.TestCase):
    def test_a_phone_that_stops_during_a_slow_finished_pass_still_gets_the_sentence_after_it(self):
        gpu = SlowFinalGPU(live_seconds=0.01)
        session = S.Session(Socket(), gpu, "he", [], live_interval=0.3)

        async def feed():
            worker = asyncio.create_task(session.run())
            for seconds, level in ((1.0, 0.3), (0.8, 0.0005), (1.0, 0.3), (0.2, 0.0005)):
                chunk = pcm(seconds, level)
                step = int(0.1 * S.RATE) * 2
                for i in range(0, len(chunk), step):
                    session.add_audio(chunk[i:i + step])
                    await asyncio.sleep(0.01)
            session.finished = True
            session.changed.set()
            await asyncio.wait_for(worker, 5)

        asyncio.run(feed())
        finals = [length for length, final in gpu.passes if final]
        self.assertEqual(len(finals), 2, gpu.passes)
        # Only the first line ended at a pause; the stop ended the second,
        # and has no pause to time it from.
        self.assertEqual(len(session.final_lag_seconds), 1, session.final_lag_seconds)


class OneBigChunk(unittest.TestCase):
    def test_a_pause_and_the_end_of_speech_are_found_inside_one_chunk(self):
        session = S.Session(Socket(), SlowGPU(live_seconds=0.01), "he", [], live_interval=0.3)
        session.add_audio(pcm(1.0, 0.3) + pcm(1.0, 0.0005) + pcm(1.0, 0.3) + pcm(0.5, 0.0005))
        self.assertEqual(len(session.pauses), 1, session.pauses)
        self.assertTrue(S.RATE <= session.pauses[0] <= S.RATE + 688, session.pauses)
        self.assertTrue(3 * S.RATE <= session.last_speech_end <= 3 * S.RATE + 688, session.last_speech_end)


class SameReadingsWhateverTheFrames(unittest.TestCase):
    """The detector's rates are per reading: an odd-sized reading at the end
    of each frame moved where speech started and stopped."""

    @staticmethod
    def frames(size):
        i = np.arange(24_000)
        speaking = ((i >= 1_600) & (i < 5_000)) | ((i >= 18_000) & (i < 21_000))
        wave = np.where(speaking, 0.05 * np.sin(2 * np.pi * 220 * i / S.RATE), 0.0003 * np.sin(2 * np.pi * 50 * i / S.RATE))
        audio = (wave * 32767).astype("<i2").tobytes()
        return [audio[at:at + size * 2] for at in range(0, len(audio), size * 2)]

    def heard(self, size):
        session = S.Session(Socket(), SlowGPU(live_seconds=0.01), "he", [], live_interval=0.3)
        for frame in self.frames(size):
            session.add_audio(frame)
        return session.last_speech_end, session.pauses

    def test_the_detector_hears_the_same_speech_whatever_size_of_frames_the_phone_sends(self):
        expected = self.heard(688)
        for size in (1_600, 441, 24_000):
            self.assertEqual(self.heard(size), expected, f"{size} samples a frame")

    def test_the_detector_reads_688_samples_at_a_time_the_43_ms_it_was_tuned_on(self):
        self.assertEqual(self.heard(1_600), (31 * 688, [8 * 688]))


class FullScale(unittest.TestCase):
    def test_the_phones_16_bit_samples_become_floats_from_minus_one_to_one(self):
        session = S.Session(Socket(), SlowGPU(live_seconds=0.01), "he", [], live_interval=0.3)
        session.add_audio(np.array([16384, -32768, 0, 32767], dtype="<i2").tobytes())
        self.assertTrue(np.allclose(session.buf, [0.5, -1.0, 0.0, 32767 / 32768]), session.buf)


class ThreeSentencesInOneSlowPass(unittest.TestCase):
    def test_three_sentences_said_during_one_slow_live_pass_come_back_as_three_lines(self):
        gpu = WindowGPU(live_seconds=2.0)
        session = S.Session(Socket(), gpu, "he", [], live_interval=0.3)

        async def feed():
            worker = asyncio.create_task(session.run())
            for seconds, level in ((0.6, 0.0005), (1.0, 0.3), (1.0, 0.0005), (1.0, 0.3), (1.0, 0.0005),
                                   (1.0, 0.3), (1.6, 0.0005)):
                chunk = pcm(seconds, level)
                step = int(0.1 * S.RATE) * 2
                for i in range(0, len(chunk), step):
                    session.add_audio(chunk[i:i + step])
                    await asyncio.sleep(0.02)
            session.finished = True
            session.changed.set()
            await asyncio.wait_for(worker, 10)

        asyncio.run(feed())
        finals = [n / S.RATE for n, final in gpu.passes if final]
        self.assertEqual(len(finals), 3, gpu.passes)
        self.assertTrue(all(seconds <= 2.5 for seconds in finals), finals)
        # The first line waited for the slow pass long after its pause.
        self.assertGreater(session.final_lag_seconds[0], 0.5, session.final_lag_seconds)


class LiveCadence(unittest.TestCase):
    def test_a_fast_card_still_waits_a_live_interval_of_new_audio_between_live_passes(self):
        gpu = SlowGPU(live_seconds=0.01)
        session = S.Session(Socket(), gpu, "he", [], live_interval=0.5)

        async def feed():
            worker = asyncio.create_task(session.run())
            chunk = pcm(2.0, 0.3)
            step = int(0.1 * S.RATE) * 2
            for i in range(0, len(chunk), step):
                session.add_audio(chunk[i:i + step])
                await asyncio.sleep(0.05)
            session.finished = True
            session.changed.set()
            await asyncio.wait_for(worker, 5)

        asyncio.run(feed())
        live = [t for t, final in gpu.passes if not final]
        self.assertTrue(2 <= len(live) <= 5, gpu.passes)


class WindowGPU(SlowGPU):
    """Remembers how much audio each pass was given."""

    async def transcribe(self, audio, language, prompt, final, hotwords=None, gate=True, beam=None):
        self.passes.append((len(audio), final))
        await asyncio.sleep(0.05 if final else self.live_seconds)
        return ("שלום" if final else "של"), 0.9, []


class GateGPU(SlowGPU):
    """Writes a line where there was a real stretch of voice, after a
    while; a short click comes back empty at once, as the voice gate
    returns it without the model."""

    async def transcribe(self, audio, language, prompt, final, hotwords=None, gate=True, beam=None):
        voiced = np.count_nonzero(np.abs(audio) > 0.1) / S.RATE
        if final and voiced < 0.5:
            return "", None, []
        await asyncio.sleep(0.2 if final else 0.01)
        return "hello", 0.9, []


class RepeatGPU(SlowGPU):
    """Writes a sentence said twice: one segment this server drops for
    its compression ratio, sent on for the phone to judge."""

    async def transcribe(self, audio, language, prompt, final, hotwords=None, gate=True, beam=None):
        await asyncio.sleep(0.01)
        return "", None, [{"text": "a b c d e. a b c d e.", "no_speech": 0.0, "logprob": -0.01, "compression": 2.9}]


class DigitalSilence(unittest.TestCase):
    def test_a_dropout_of_zeros_leaves_a_hum_a_hum(self):
        detector = S.EnergyVoiceDetector()
        hum = 0.007 * np.sin(np.arange(1024) * 0.3)
        for _ in range(235):
            detector.is_speech(hum)
        floor = detector.floor
        for _ in range(8):
            detector.is_speech(np.zeros(1024))
        for _ in range(30):
            detector.is_speech(np.zeros(0))
        self.assertEqual(detector.floor, floor)
        self.assertEqual(sum(detector.is_speech(hum) for _ in range(50)), 0)
        self.assertTrue(detector.is_speech(0.05 * np.sin(np.arange(1024) * 0.3)))


def silero_by_level(audio, options=None):
    """Silero as it behaves on very quiet speech: it hears the words the
    energy detector puts under its floor."""
    stamps = []
    for at in range(0, len(audio), 160):
        if np.max(np.abs(audio[at:at + 160])) < 0.0007:
            continue
        end = min(at + 160, len(audio))
        if stamps and at - stamps[-1]["end"] < S.RATE // 10:
            stamps[-1]["end"] = end
        else:
            stamps.append({"start": at, "end": end})
    return stamps


class QuietEndOfASentence(unittest.TestCase):
    """The end of a sentence said more softly than the energy detector
    hears (FLEURS he-34 and he-32 lost their last words this way)."""

    LOUD, SOFT, NOTHING = 0.3, 0.0012, 0.0

    def play(self, stretches, step_seconds=0.02, silero=silero_by_level, live_seconds=0.01):
        gpu = WindowGPU(live_seconds)
        session = S.Session(Socket(), gpu, "he", [], live_interval=0.3)

        async def feed():
            worker = asyncio.create_task(session.run())
            step = int(0.1 * S.RATE) * 2
            for seconds, level in stretches:
                chunk = pcm(seconds, level)
                for i in range(0, len(chunk), step):
                    session.add_audio(chunk[i:i + step])
                    await asyncio.sleep(step_seconds)
            session.finished = True
            session.changed.set()
            await asyncio.wait_for(worker, 10)

        with mock.patch.object(S, "get_speech_timestamps", silero):
            asyncio.run(feed())
        frames = [json.loads(m) for m in session.ws.sent]
        return [f["end_s"] for f in frames if f["final"]], [n / S.RATE for n, final in gpu.passes if final]

    def test_soft_words_after_a_comma_are_in_the_line_with_the_words_before_it(self):
        ends, lengths = self.play([(0.6, self.NOTHING), (1.5, self.LOUD), (1.5, self.SOFT), (1.6, self.NOTHING)])
        self.assertEqual(len(ends), 1, ends)
        self.assertAlmostEqual(ends[0], 3.9, delta=0.06)

    def test_soft_words_the_stop_came_right_after_are_in_the_line(self):
        ends, lengths = self.play([(0.6, self.NOTHING), (1.5, self.LOUD), (0.5, self.SOFT)])
        self.assertEqual(len(ends), 1, ends)
        self.assertAlmostEqual(ends[0], 2.6, delta=0.06)

    def test_loud_words_after_soft_ones_do_not_write_any_of_them_twice(self):
        ends, lengths = self.play([(0.6, self.NOTHING), (1.0, self.LOUD), (1.2, self.SOFT), (1.0, self.LOUD),
                                   (1.6, self.NOTHING)])
        self.assertEqual(len(ends), 1, ends)
        self.assertAlmostEqual(ends[0], 4.1, delta=0.06)
        # One window from the half second of lead-in on, so nothing in it twice.
        self.assertEqual(len(lengths), 1, lengths)
        self.assertAlmostEqual(lengths[0], ends[0] - (0.6 - S.Session.leading_keep), delta=0.05)

    def test_a_voice_the_detector_never_hears_again_does_not_hold_the_line_open(self):
        ends, lengths = self.play([(0.6, self.NOTHING), (1.5, self.LOUD), (9.0, self.SOFT)], step_seconds=0.01)
        self.assertEqual(len(ends), 1, ends)
        self.assertAlmostEqual(ends[0], 2.1 + S.Session.quiet_voice_most + S.Session.trailing_pad, delta=0.1)

    def test_a_soft_voice_after_a_real_pause_does_not_stretch_the_line(self):
        ends, lengths = self.play([(0.6, self.NOTHING), (1.5, self.LOUD), (1.0, self.NOTHING), (1.0, self.SOFT),
                                   (1.6, self.NOTHING)])
        self.assertEqual(len(ends), 1, ends)
        self.assertAlmostEqual(ends[0], 2.4, delta=0.06)

    def test_a_pause_a_slow_pass_left_waiting_still_ends_the_line_after_its_soft_tail(self):
        ends, lengths = self.play([(0.6, self.NOTHING), (1.5, self.LOUD), (0.3, self.SOFT), (1.0, self.NOTHING),
                                   (1.5, self.LOUD), (1.6, self.NOTHING)], step_seconds=0.1, live_seconds=1.5)
        self.assertEqual(len(ends), 2, ends)
        self.assertAlmostEqual(ends[0], 2.7, delta=0.06)

    def test_a_full_buffer_keeps_the_soft_words_before_a_waiting_pause(self):
        class Phone(Socket):
            async def send(self, text):
                await super().send(text)
                if json.loads(text).get("final"):
                    session.finished = True

        heard = []

        def counting(audio, options=None):
            heard.append(len(audio))
            return silero_by_level(audio)

        gpu = WindowGPU(live_seconds=0.01)
        session = S.Session(Phone(), gpu, "he", [], live_interval=0.3)
        session.add_audio(pcm(0.6, self.NOTHING) + pcm(1.5, self.LOUD) + pcm(0.6, self.SOFT)
                          + pcm(1.2, self.NOTHING) + pcm(1.0, self.LOUD) * 24 + pcm(1.6, self.NOTHING))
        with mock.patch.object(S, "get_speech_timestamps", counting):
            asyncio.run(asyncio.wait_for(session.run(), 10))
        ends = [f["end_s"] for f in map(json.loads, session.ws.sent) if f.get("final")]
        self.assertEqual(len(ends), 2, ends)
        self.assertAlmostEqual(ends[0], 3.0, delta=0.06)
        self.assertAlmostEqual(ends[1], 28.2, delta=0.06)
        self.assertTrue(heard)
        self.assertLessEqual(max(heard), (session.quiet_lead + session.quiet_voice_most) * S.RATE)
        self.assertTrue(all(n <= session.max_utterance * S.RATE for n, _ in gpu.passes), gpu.passes)

    def test_a_stop_at_the_length_limit_keeps_the_last_soft_half_second(self):
        gpu = WindowGPU(live_seconds=0.01)
        session = S.Session(Socket(), gpu, "he", [], live_interval=0.3)
        session.add_audio(pcm(1.0, self.LOUD) * 27 + pcm(0.5, self.LOUD) + pcm(0.5, self.SOFT))
        session.finished = True
        with mock.patch.object(S, "get_speech_timestamps", silero_by_level):
            asyncio.run(asyncio.wait_for(session.run(), 10))
        self.assertEqual(gpu.passes, [(28 * S.RATE, True)])

    def test_a_live_line_keeps_a_soft_last_word_right_at_the_length_limit(self):
        class Phone(Socket):
            async def send(self, text):
                await super().send(text)
                frame = json.loads(text)
                if frame["type"] == "text":
                    if frame["final"]:
                        session.finished = True
                    else:
                        session.add_audio(tail)

        audio = pcm(1.0, self.LOUD) * 27 + pcm(0.5, self.LOUD)
        tail = pcm(0.5, self.SOFT)
        for heard in (True, False):
            with self.subTest(heard=heard):
                gpu = WindowGPU(live_seconds=0.01)
                session = S.Session(Phone(), gpu, "he", [], live_interval=0.3)
                session.add_audio(audio)
                detector = silero_by_level if heard else lambda audio, options=None: []
                with mock.patch.object(S, "get_speech_timestamps", detector):
                    asyncio.run(asyncio.wait_for(session.run(), 10))
                ends = [f["end_s"] for f in map(json.loads, session.ws.sent) if f.get("final")]
                self.assertEqual(len(ends), 1, ends)
                self.assertEqual(gpu.passes[:-1], [(len(audio) // 2, False)])
                if heard:
                    self.assertEqual(gpu.passes[-1], (28 * S.RATE, True))
                    self.assertEqual(ends[0], 28.0)
                else:
                    self.assertAlmostEqual(ends[0], 27.8, delta=0.06)

    def test_the_last_partial_detector_block_only_needs_a_voice_check_when_soft(self):
        class Phone(Socket):
            async def send(self, text):
                await super().send(text)
                if json.loads(text).get("final"):
                    calls.append(detector.call_count)
                    session.finished = True

        cap = int(S.Session.max_utterance * S.RATE)
        tail = cap % S.DETECTOR_BLOCK
        self.assertGreater(tail, 0)
        loud = (pcm(1.0, self.LOUD) * 28)[:2 * (cap - tail)]
        for level in (self.SOFT, self.LOUD, self.NOTHING):
            with self.subTest(level=level):
                calls = []
                gpu = WindowGPU(live_seconds=0.01)
                session = S.Session(Phone(), gpu, "he", [], live_interval=0.3)
                session.add_audio(loud + pcm(1.0, level)[:2 * tail])
                with mock.patch.object(S, "get_speech_timestamps", side_effect=silero_by_level) as detector:
                    asyncio.run(asyncio.wait_for(session.run(), 10))
                if level == self.SOFT:
                    self.assertEqual(gpu.passes, [(cap, True)])
                    self.assertEqual(calls, [1])
                else:
                    self.assertLess(gpu.passes[0][0], cap)
                    self.assertEqual(calls[0], 0)

    def test_later_speech_does_not_split_a_confirmed_soft_word_at_the_cap(self):
        first = pcm(1.0, self.LOUD) * 27 + pcm(0.5, self.LOUD) + pcm(0.5, self.SOFT)
        more = pcm(1.0, self.NOTHING) + pcm(1.5, self.LOUD) + pcm(1.5, self.NOTHING)

        def finish():
            session.add_audio(more)
            session.finished = True

        async def play():
            loop = asyncio.get_running_loop()

            def detect(audio, options=None):
                if not session.finished:
                    loop.call_soon_threadsafe(finish)
                return silero_by_level(audio)

            with mock.patch.object(S, "get_speech_timestamps", detect):
                await asyncio.wait_for(session.run(), 10)

        for during_check in (False, True):
            with self.subTest(during_check=during_check):
                gpu = WindowGPU(live_seconds=0.01)
                session = S.Session(Socket(), gpu, "he", [], live_interval=0.3)
                session.add_audio(first)
                if not during_check:
                    finish()
                asyncio.run(play())
                self.assertEqual(gpu.passes[0], (28 * S.RATE, True))
                self.assertEqual(len(gpu.passes), 2, gpu.passes)
                self.assertAlmostEqual(gpu.passes[1][0] / S.RATE, 2.8, delta=0.06)

    def test_a_real_pause_between_two_sentences_waiting_together_is_not_bridged(self):
        session = S.Session(Socket(), WindowGPU(live_seconds=0.01), "he", [], live_interval=0.3)
        # The first sentence ends just inside a detector reading, which rounds
        # its end 40 ms later; the second starts too softly for the detector.
        end_of_first = 48 * S.DETECTOR_BLOCK + 50
        session.add_audio(pcm(0.6, self.NOTHING) + pcm(end_of_first / S.RATE - 0.6, self.LOUD)
                          + pcm(S.Session.pause + 0.03, self.NOTHING) + pcm(0.4, self.SOFT) + pcm(1.5, self.LOUD)
                          + pcm(1.6, self.NOTHING))
        session.finished = True

        with mock.patch.object(S, "get_speech_timestamps", silero_by_level):
            asyncio.run(asyncio.wait_for(session.run(), 10))
        ends = [f["end_s"] for f in map(json.loads, session.ws.sent) if f["final"]]
        self.assertEqual(len(ends), 2, ends)
        self.assertLess(ends[0], end_of_first / S.RATE + S.Session.pause, ends)

    def test_the_server_keeps_answering_while_silero_looks_for_the_end_of_the_voice(self):
        checking, answered = threading.Event(), threading.Event()
        waits = []

        def slow_silero(audio, options=None):
            checking.set()
            waits.append(answered.wait(2))
            return silero_by_level(audio)

        async def another_phone():
            other = S.Session(Socket(), WindowGPU(live_seconds=0.01), "he", [], live_interval=0.3)
            while not checking.is_set():
                await asyncio.sleep(0.01)
            other.add_audio(pcm(0.1, self.LOUD))
            answered.set()

        async def both():
            session = S.Session(Socket(), WindowGPU(live_seconds=0.01), "he", [], live_interval=0.3)
            session.add_audio(pcm(1.5, self.LOUD) + pcm(1.0, self.NOTHING))
            session.finished = True
            await asyncio.wait_for(asyncio.gather(session.run(), another_phone()), 10)

        with mock.patch.object(S, "get_speech_timestamps", slow_silero):
            asyncio.run(both())
        self.assertTrue(waits and all(waits), waits)

    def test_silero_reads_only_the_end_of_a_long_line(self):
        heard = []

        def counting(audio, options=None):
            heard.append(len(audio) / S.RATE)
            return silero_by_level(audio)

        ends, lengths = self.play([(12.0, self.LOUD), (1.0, self.SOFT), (1.6, self.NOTHING)], step_seconds=0.005,
                                  silero=counting)
        self.assertEqual(len(ends), 1, ends)
        self.assertAlmostEqual(ends[0], 13.3, delta=0.06)
        self.assertTrue(heard)
        self.assertLessEqual(max(heard), S.Session.quiet_lead + S.Session.quiet_voice_most + 0.1, heard)

    def test_a_noise_silero_hears_no_voice_in_does_not_stretch_the_line(self):
        ends, lengths = self.play([(0.6, self.NOTHING), (1.5, self.LOUD), (1.5, self.SOFT), (1.6, self.NOTHING)],
                                  silero=lambda audio, options=None: [])
        self.assertEqual(len(ends), 1, ends)
        self.assertAlmostEqual(ends[0], 2.4, delta=0.06)


CLIPS_DIR = os.path.join(os.path.dirname(SERVER_DIR), "scripts", "model-release", "clips")
LOUDEST_FRAME_RMS = 0.1
FRAME = 160


def frame_loudness(audio):
    whole = len(audio) - len(audio) % FRAME
    return np.sqrt(np.mean(audio[:whole].reshape(-1, FRAME) ** 2, axis=1))


def read_clip(name):
    """A clip scaled so its loudest 10 ms is the same for all of them: they
    differ a hundredfold in level, and one stand-in for Silero has to fit
    every one."""
    import wave
    with wave.open(os.path.join(CLIPS_DIR, name)) as clip:
        assert (clip.getframerate(), clip.getnchannels(), clip.getsampwidth()) == (S.RATE, 1, 2), name
        audio = np.frombuffer(clip.readframes(clip.getnframes()), dtype="<i2").astype(np.float32) / 32768.0
    return audio * (LOUDEST_FRAME_RMS / frame_loudness(audio).max())


def voice_by_loudness(audio, options=None):
    """Silero as the voice a tenth as loud as the loudest 10 ms, gaps under
    0.1 s closed."""
    stretches = []
    for number in np.flatnonzero(frame_loudness(audio) >= 0.1 * LOUDEST_FRAME_RMS):
        start, end = number * FRAME, (number + 1) * FRAME
        if stretches and start - stretches[-1]["end"] < S.RATE // 10:
            stretches[-1]["end"] = end
        else:
            stretches.append({"start": start, "end": end})
    return stretches


class FinalLineDelay(unittest.TestCase):
    """How long after someone stops talking the finished line is sent.

    The five clips of scripts/model-release/clips are played in virtual time in
    100 ms frames, as the phone sends them, each followed by 1.5 s of quiet.
    The model is stood in for by a pass that takes 0.05 s, and Silero by the
    clip's own loudness, so what is timed is this server's own waiting: the
    pause, the voice check at its end and the hand-over to the model. The
    time the model itself takes depends on the computer and is not in it.

    The median is about 0.84 s. Allow a little more than one frame,
    so a quarter-second wait fails even on an otherwise idle machine."""

    CLIPS = ("00.wav", "01.wav", "02.wav", "03.wav", "04.wav")
    QUIET_AFTER = 1.5
    FRAME_SECONDS = 0.1
    MEDIAN_BUDGET_SECONDS = 1.0

    async def delay_after(self, name):
        clock = asyncio.get_running_loop().time
        audio = read_clip(name)
        speech_end = voice_by_loudness(audio)[-1]["end"] / S.RATE
        sent = []

        class Clocked:
            async def send(self, text):
                if json.loads(text)["final"]:
                    sent.append(clock())

        session = S.Session(Clocked(), SlowGPU(live_seconds=0.01), "he", [], live_interval=0.3)
        samples = np.concatenate([audio, np.zeros(int(self.QUIET_AFTER * S.RATE), dtype=np.float32)])
        step = int(self.FRAME_SECONDS * S.RATE)
        worker = asyncio.create_task(session.run())
        start = clock()
        for i in range(0, len(samples), step):
            await asyncio.sleep(max(0.0, start + (i + step) / S.RATE - clock()))
            session.add_chunk(samples[i:i + step])
        at_end = clock()
        session.finished = True
        session.changed.set()
        await asyncio.wait_for(worker, 10)
        self.assertTrue(sent, name)
        self.assertLess(sent[-1], at_end, f"{name}: the last line came only when the stream ended")
        return sent[-1] - (start + speech_end)

    def play_all(self):
        async def together():
            return await asyncio.gather(*(self.delay_after(name) for name in self.CLIPS))

        # No network or real model here. Advance only by the requested
        # wait, and run the fake voice check before advancing again.
        class Clock(selectors.DefaultSelector):
            now = 0.0

            def select(self, timeout=None):
                if timeout is None:
                    raise AssertionError("no pending frame or pass")
                self.now += timeout
                return []

        async def inline(executor, function, *args):
            return function(*args)

        clock = Clock()
        with contextlib.closing(asyncio.SelectorEventLoop(clock)) as loop, \
                mock.patch.object(S, "get_speech_timestamps", voice_by_loudness):
            loop.time = lambda: clock.now
            loop.run_in_executor = inline
            return loop.run_until_complete(together())

    def test_the_median_wait_for_a_finished_line_stays_in_budget(self):
        delays = sorted(float(d) for d in self.play_all())
        median, worst = delays[len(delays) // 2], delays[-1]
        print(f"FINAL-LINE-DELAY server median {median:.2f} s, worst {worst:.2f} s, "
              f"all {[round(d, 2) for d in delays]}")
        self.assertLessEqual(median, self.MEDIAN_BUDGET_SECONDS, delays)


def tone(amplitude, count=1024):
    return amplitude * np.sin(np.arange(count) * 0.3)


def swift_source(*parts):
    with open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "Sources", *parts), encoding="utf-8") as f:
        return f.read()


class ServerRelease(unittest.TestCase):
    def test_a_stamped_install_reports_its_release_and_any_other_dev(self):
        with tempfile.TemporaryDirectory() as folder:
            self.assertEqual(S.link_status.server_release(folder), "dev")
            stamp = os.path.join(folder, "VERSION")
            for written, expected in (("v0.4.130\n", "v0.4.130"), ("v0.4.130-3-g1a2b3c4\r\n", "v0.4.130-3-g1a2b3c4"),
                                      ("\ufeffv0.4.131\n", "v0.4.131"), ("\n", "dev"), ("x" * 500, "x" * 64)):
                with open(stamp, "w", encoding="utf-8") as f:
                    f.write(written)
                self.assertEqual(S.link_status.server_release(folder), expected, written[:20])
            with open(stamp, "wb") as f:
                f.write(b"\xff\xfe\x00")
            self.assertEqual(S.link_status.server_release(folder), "dev")

    def test_a_server_run_from_the_repository_is_dev(self):
        self.assertEqual(S.SERVER_RELEASE, "dev")

    def test_both_phones_need_the_same_release(self):
        swift = swift_source("OzenKit", "HomeServerUpdate.swift")
        with open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "android", "core", "src", "main", "kotlin",
                               "com", "arbelonson", "ozen", "core", "HomeServerUpdate.kt"), encoding="utf-8") as f:
            kotlin = f.read()
        needed = r'OLDEST_CURRENT = "(v[0-9.]+)"|oldestCurrent = "(v[0-9.]+)"'
        self.assertEqual([next(filter(None, m)) for m in re.findall(needed, swift)],
                         [next(filter(None, m)) for m in re.findall(needed, kotlin)])
        self.assertEqual(len(re.findall(needed, swift)), 1)


class CutLikeThePhone(unittest.TestCase):
    """The server cuts lines with the numbers the phone's own Whisper
    engine was measured with; these read them from the Swift files."""

    def test_pauses_pads_the_length_limit_and_the_long_cut_match_the_phones_whisper_engine(self):
        engine = swift_source("OzenPlatform", "WhisperKitEngine.swift")
        lets = dict(re.findall(r"private let (\w+) = ([0-9][0-9_.]*)", engine))
        pairs = {"pauseSeconds": S.Session.pause, "trailingPadSeconds": S.Session.trailing_pad,
                 "leadingKeepSeconds": S.Session.leading_keep, "maxUtteranceSeconds": S.Session.max_utterance,
                 "longCutLookBackSeconds": S.Session.cut_look_back, "longCutFrameSeconds": S.Session.cut_frame,
                 "sampleRate": S.RATE}
        for name, value in pairs.items():
            self.assertIn(name, lets)
            self.assertEqual(float(lets[name]), value, name)

    def test_the_line_detector_is_the_phones_detector_for_whisper_lines(self):
        found = re.search(r"forWhisperLines\(\) -> EnergyVoiceDetector \{\s*EnergyVoiceDetector\("
                          r"noiseFloorRatio: ([0-9.]+), steadyNoiseFloorRatio: ([0-9.]+)\)",
                          swift_source("OzenKit", "EnergyVoiceDetector.swift"))
        detector = S.Session(None, None, "he", [], 0.3).detector
        self.assertEqual((detector.ratio, detector.steady_ratio), (float(found.group(1)), float(found.group(2))))


class Detector(unittest.TestCase):
    """The cases of Tests/OzenKitTests/EnergyVoiceDetectorTests.swift that
    PCM16 can carry, with the same numbers, so the port can't drift from
    the phone's detector unnoticed."""

    def test_the_port_keeps_every_number_of_the_swift_detector(self):
        original = swift_source("OzenKit", "EnergyVoiceDetector.swift")
        defaults = dict(re.findall(r"(\w+): (?:Float|Int) = ([0-9][0-9_.e-]*)", original))
        port = S.EnergyVoiceDetector()
        pairs = {"absoluteThreshold": port.absolute, "noiseFloorRatio": port.ratio,
                 "steadyNoiseFloorRatio": port.steady_ratio, "noiseSwingRate": port.swing_rate,
                 "floorFallRate": port.fall, "floorRiseRate": port.rise, "maximumNoiseFloor": port.max_floor,
                 "initialNoiseFloor": port.floor, "recentWindowSamples": port.window,
                 "recentMinimumRiseRate": port.recent_rise, "noiseSwingDecibels": port.swing,
                 "digitalSilence": port.digital_silence}
        for name, value in pairs.items():
            self.assertIn(name, defaults)
            self.assertEqual(float(defaults[name]), value, name)

    def test_the_margin_over_the_floor_grows_with_the_rooms_swing_from_6_to_8_db(self):
        detector = S.EnergyVoiceDetector()
        for swing, ratio in [(0.0, 2.0), (1.0, 2.0 * 10 ** (1 / 20)), (2.0, 2.5), (10.0, 2.5)]:
            detector.swing = swing
            self.assertAlmostEqual(detector._ratio_now(), ratio, places=6, msg=swing)

    def test_the_floor_follows_the_quietest_moment_of_the_last_three_seconds_even_a_single_one(self):
        detector = S.EnergyVoiceDetector()
        for index in range(90):
            detector.is_speech(tone(0.0007 if index % 30 == 0 else 0.01, 1600))
        self.assertLess(detector.floor, float(np.sqrt(np.mean(np.square(tone(0.0007, 1600))))) + 1e-9)

    def test_the_swing_is_measured_from_the_quietest_chunk_to_the_fifth_quietest(self):
        detector = S.EnergyVoiceDetector()
        for index in range(30):
            detector.is_speech(tone(0.001 if index < 6 else 0.01, 1600))
        self.assertAlmostEqual(detector.swing, 2.0 + (20.0 - 2.0) * 0.02, places=6)

    def test_an_empty_piece_of_audio_is_not_speech(self):
        self.assertFalse(S.EnergyVoiceDetector().is_speech(np.zeros(0, dtype=np.float32)))

    def test_silence_is_not_speech_and_talk_across_the_table_is(self):
        detector = S.EnergyVoiceDetector()
        self.assertFalse(detector.is_speech(np.zeros(1024)))
        self.assertFalse(detector.is_speech(tone(0.0008)))
        self.assertTrue(detector.is_speech(tone(0.0025)))
        self.assertTrue(detector.is_speech(tone(0.05)))

    def test_a_long_stretch_of_speech_with_the_gaps_speech_has_stays_speech(self):
        detector = S.EnergyVoiceDetector()
        words = heard = 0
        for index in range(3_000):
            if index % 7 < 5:
                words += 1
                heard += detector.is_speech(tone(0.01))
            else:
                detector.is_speech(tone(0.0005))
        self.assertEqual(heard, words)
        self.assertLess(detector.floor, 0.001)

    def test_a_steady_hum_stops_counting_as_speech_within_seconds(self):
        detector = S.EnergyVoiceDetector()
        hum = tone(0.009)
        self.assertTrue(detector.is_speech(hum))
        for _ in range(156):
            detector.is_speech(hum)
        self.assertFalse(detector.is_speech(hum))
        self.assertTrue(detector.is_speech(tone(0.05)))

    def test_without_the_recent_minimum_a_steady_hum_stays_speech(self):
        detector = S.EnergyVoiceDetector()
        detector.window = 10**12
        hum = tone(0.009)
        for _ in range(156):
            detector.is_speech(hum)
        self.assertTrue(detector.is_speech(hum))

    def test_steady_noise_lowers_the_margin_to_6_db_and_swinging_noise_keeps_8(self):
        steady = S.EnergyVoiceDetector()
        self.assertAlmostEqual(steady._ratio_now(), 2.5, delta=0.01)
        for _ in range(600):
            steady.is_speech(tone(0.002, 1600))
        self.assertLess(steady.swing, 0.5)
        self.assertLess(steady._ratio_now(), 2.15)
        self.assertTrue(steady.is_speech(tone(0.0042, 1600)))

        swinging = S.EnergyVoiceDetector()
        for i in range(600):
            decibels = (i * 7) % 13 - 6
            swinging.is_speech(tone(0.002 * 10 ** (decibels / 20), 1600))
        self.assertGreater(swinging.swing, 2)
        self.assertAlmostEqual(swinging._ratio_now(), 2.5, delta=0.01)

    def test_the_servers_line_hears_a_voice_5_db_over_a_hum_that_the_default_misses(self):
        hum = tone(0.002, 1600)
        quiet_voice = tone(0.002 * 10 ** (5 / 20), 1600)
        standard = S.EnergyVoiceDetector()
        server = S.Session(Socket(), GateGPU(0.01), "he", [], live_interval=0.3).detector
        for _ in range(600):
            standard.is_speech(hum)
            server.is_speech(hum)
        self.assertFalse(standard.is_speech(quiet_voice))
        self.assertTrue(server.is_speech(quiet_voice))
        self.assertFalse(server.is_speech(hum))

    def test_a_window_only_a_few_chunks_long_keeps_the_margin_cautious(self):
        detector = S.EnergyVoiceDetector()
        detector.window = 3_200
        for i in range(600):
            detector.is_speech(tone(0.001 if i % 2 == 0 else 0.004, 1600))
        self.assertAlmostEqual(detector._ratio_now(), 2.5, delta=0.01)

    def test_five_chunks_in_the_window_tell_how_a_hum_swings_and_four_do_not(self):
        ratios = []
        for chunks in (5, 4):
            detector = S.EnergyVoiceDetector()
            detector.window = chunks * 1600
            for _ in range(600):
                detector.is_speech(tone(0.002, 1600))
            ratios.append(detector._ratio_now())
        self.assertAlmostEqual(ratios[0], 2.0, delta=0.01)
        self.assertAlmostEqual(ratios[1], 2.5, delta=0.01)

    def test_the_floor_is_capped_so_a_loud_fan_cannot_hide_a_voice_over_it(self):
        detector = S.EnergyVoiceDetector()
        for _ in range(1_000):
            detector.is_speech(tone(0.1))
        self.assertEqual(detector.floor, detector.max_floor)
        self.assertTrue(detector.is_speech(tone(0.15)))

    def test_the_floor_falls_quickly_when_the_room_gets_quieter(self):
        detector = S.EnergyVoiceDetector()
        detector.floor = 0.02
        for _ in range(20):
            detector.is_speech(tone(0.0002))
        self.assertLess(detector.floor, 0.001)

    def test_the_floor_creeps_up_to_a_steady_sound_under_the_line_and_never_past_it(self):
        detector = S.EnergyVoiceDetector()
        sound = tone(0.001)
        level = float(np.sqrt(np.mean(np.square(sound))))
        highest = 0.0
        for _ in range(500):
            self.assertFalse(detector.is_speech(sound))
            highest = max(highest, detector.floor)
        self.assertLessEqual(highest, level * 1.0001)
        self.assertGreater(highest, 0.9 * level)


def alternating(count, gap=range(0)):
    samples = np.where(np.arange(count) % 2 == 0, 0.5, -0.5)
    samples[gap.start:gap.stop] = 0
    return samples


class QuietestPoint(unittest.TestCase):
    """The cases of Tests/OzenKitTests/UtteranceCutTests.swift."""

    def test_the_cut_goes_into_the_quiet_between_words(self):
        cut = S.quietest_point(alternating(16_000, range(12_000, 12_800)), 16_000, 8_000, 400)
        # The middle of the last frame that is all silence.
        self.assertEqual(cut, 12_600)

    def test_a_gap_older_than_the_look_back_is_not_reached_for(self):
        cut = S.quietest_point(alternating(16_000, range(1_000, 1_800)), 16_000, 4_000, 400)
        self.assertGreaterEqual(cut, 12_000)

    def test_with_nothing_quieter_anywhere_the_latest_point_wins(self):
        cut = S.quietest_point(alternating(16_000), 16_000, 4_000, 400)
        self.assertTrue(15_000 <= cut <= 16_000, cut)

    def test_too_little_audio_or_nonsense_arguments_leave_the_cut_where_it_was_asked_for(self):
        self.assertEqual(S.quietest_point(alternating(100), 100, 4_000, 400), 100)
        self.assertEqual(S.quietest_point(np.zeros(0), 50, 10, 4), 0)
        self.assertEqual(S.quietest_point(alternating(1_000), 5_000, 1_000, 0), 1_000)
        self.assertEqual(S.quietest_point(alternating(1_000), -3, 1_000, 100), 0)


class UnchangedSpectrum:
    """GTCRN's inputs and outputs, with the spectrum handed back as it came."""

    def __init__(self, *args, **kwargs):
        pass

    def run(self, names, inputs):
        return inputs["mix"], inputs["conv_cache"], inputs["tra_cache"], inputs["inter_cache"]


class Cleaner(unittest.TestCase):
    def cleaner(self, mix):
        with mock.patch.object(E.onnxruntime, "InferenceSession", UnchangedSpectrum, create=True):
            return E.StreamingEnhancer("gtcrn_simple.onnx", mix)

    def test_with_a_model_that_changes_nothing_the_mix_is_the_input_a_hop_late(self):
        cleaner = self.cleaner(0.3)
        audio = (0.3 * np.sin(np.arange(16_000) * 0.05)).astype(np.float32)
        out = np.concatenate([cleaner.process(audio[i:i + 100]) for i in range(0, len(audio), 100)])
        self.assertEqual(len(out), 16_000 // E.HOP * E.HOP)
        self.assertTrue(np.allclose(out[:E.HOP], 0))
        self.assertTrue(np.allclose(out[E.HOP:], audio[:len(out) - E.HOP], atol=1e-4))

    def test_the_cleaner_runs_on_the_cpu_and_leaves_the_card_to_whisper(self):
        opened = []
        with mock.patch.object(E.onnxruntime, "InferenceSession", lambda *a, **kw: opened.append(kw), create=True):
            E.StreamingEnhancer("gtcrn_simple.onnx", 0.5)
        self.assertEqual(opened, [{"providers": ["CPUExecutionProvider"]}])

    def test_each_full_hop_comes_out_as_soon_as_it_is_in(self):
        cleaner = self.cleaner(0.5)
        self.assertEqual(len(cleaner.process(np.zeros(E.HOP - 1, np.float32))), 0)
        self.assertEqual(len(cleaner.process(np.zeros(1, np.float32))), E.HOP)

    def test_frames_fade_in_and_out_as_the_model_was_trained_on(self):
        self.assertEqual(E.WINDOW[0], 0)
        self.assertAlmostEqual(float(E.WINDOW[E.N_FFT // 2]), 1.0, places=6)


def slow_wave(peak, count=16_000):
    return (peak * np.sin(np.arange(count) * 0.05)).astype(np.float32)


class SpeechGain(unittest.TestCase):
    """The cases of Tests/OzenKitTests/SpeechGainTests.swift."""

    def test_speech_from_across_the_room_is_brought_up_to_a_level_a_16_bit_file_keeps(self):
        peak = np.abs(S.speech_gain(slow_wave(0.01))).max()
        self.assertTrue(0.45 < peak <= 0.55, peak)

    def test_a_voice_just_under_the_level_gets_the_small_lift_it_needs(self):
        peak = np.abs(S.speech_gain(slow_wave(0.4))).max()
        self.assertTrue(0.48 < peak <= 0.52, peak)

    def test_a_click_below_zero_is_held_to_the_range_too(self):
        samples = slow_wave(0.01)
        samples[8_000] = -0.9
        self.assertEqual(S.speech_gain(samples)[8_000], -1)

    def test_speech_that_is_already_loud_is_left_as_it_is(self):
        loud = slow_wave(0.8)
        self.assertTrue(np.array_equal(S.speech_gain(loud), loud))

    def test_one_click_does_not_decide_the_level_or_leave_the_range_once_raised(self):
        samples = slow_wave(0.01)
        samples[8_000] = 0.9
        raised = S.speech_gain(samples)
        self.assertEqual(raised[8_000], 1)
        self.assertLess(abs(raised[8_001]), 0.6)
        self.assertGreater(np.sort(np.abs(raised))[len(raised) // 2], 0.2)

    def test_near_silence_is_not_blown_up_into_a_roar(self):
        self.assertAlmostEqual(float(np.abs(S.speech_gain(slow_wave(0.00001))).max()), 0.001, delta=0.00001)
        for audio in (np.zeros(100, dtype=np.float32), np.zeros(0, dtype=np.float32),
                      np.array([np.nan, np.inf], dtype=np.float32)):
            self.assertTrue(np.array_equal(S.speech_gain(audio), audio, equal_nan=True))


class Summary(unittest.TestCase):
    def play(self, pieces, gpu=None):
        session = S.Session(Socket(), gpu or GateGPU(0.01), "he", [], live_interval=0.3)

        async def feed():
            worker = asyncio.create_task(session.run())
            for seconds, level in pieces:
                session.add_audio(pcm(seconds, level))
                await asyncio.sleep(0.4 if level < 0.01 else 0.05)
            session.finished = True
            session.changed.set()
            await asyncio.wait_for(worker, 5)

        asyncio.run(feed())
        return session.summary()

    def test_lines_the_voice_gate_skipped_do_not_make_the_pass_look_fast(self):
        summary = self.play([(1.5, 0.3), (1.6, 0.0005), (0.2, 0.3), (1.6, 0.0005), (0.2, 0.3), (1.6, 0.0005)])
        self.assertIn("1 lines, 2 finished empty", summary)
        median = float(summary.split("finished-line pass median ")[1].split(" s")[0])
        self.assertGreaterEqual(median, 0.15, summary)
        self.assertLess(median, 1.0, summary)

    def test_a_session_of_only_noise_still_says_how_many_lines_came_back_empty(self):
        summary = self.play([(0.2, 0.3), (1.6, 0.0005), (0.2, 0.3), (1.6, 0.0005)])
        self.assertIn("no lines, 2 finished empty", summary)

    def test_the_figures_are_minutes_heard_the_middle_and_worst_pass_and_the_middle_wait(self):
        session = S.Session(Socket(), GateGPU(0.01), "he", [], live_interval=0.3)
        session.offset = 600 * S.RATE
        session.lines, session.final_seconds, session.final_lag_seconds = 4, [0.4, 0.2, 0.9, 0.3], [0.5, 0.1, 0.3, 0.2]
        self.assertEqual(session.summary(), "10.0 min of audio, 4 lines, 0 finished empty, finished-line pass median "
                                            "0.40 s, worst 0.90 s, wait after the pause median 0.30 s")

    def test_a_line_left_to_the_phone_is_not_counted_empty(self):
        summary = self.play([(1.5, 0.3), (1.6, 0.0005)], gpu=RepeatGPU(0.01))
        self.assertIn("no lines, 0 finished empty, 1 left to the phone's filter", summary)


class ContextOption(unittest.TestCase):
    def test_each_finished_line_is_given_the_lines_before_it(self):
        class ContextGPU(SlowGPU):
            context = True

            def __init__(self):
                super().__init__(live_seconds=0.01)
                self.prompts = []

            async def transcribe(self, audio, language, prompt, final, hotwords=None, gate=True, beam=None):
                if final:
                    self.prompts.append(prompt)
                return await super().transcribe(audio, language, prompt, final, hotwords, gate, beam)

        gpu = ContextGPU()
        session = S.Session(Socket(), gpu, "he", [], live_interval=0.3)

        async def feed():
            worker = asyncio.create_task(session.run())
            for _ in range(3):
                session.add_audio(pcm(1.5, 0.3))
                await asyncio.sleep(0.05)
                session.add_audio(pcm(1.6, 0.0005))
                await asyncio.sleep(0.4)
            session.finished = True
            session.changed.set()
            await asyncio.wait_for(worker, 5)

        asyncio.run(feed())
        self.assertEqual(gpu.prompts, [None, "שלום", "שלום שלום"])


class LongLine(unittest.TestCase):
    def test_a_line_cut_for_length_stays_within_the_limit_after_a_slow_pass(self):
        gpu = WindowGPU(live_seconds=1.3)
        session = S.Session(Socket(), gpu, "he", [], live_interval=0.3)
        session.max_utterance = 2.0
        session.cut_look_back = 0.2

        async def feed():
            worker = asyncio.create_task(session.run())
            chunk = pcm(6.0, 0.3)
            step = int(0.1 * S.RATE) * 2
            for i in range(0, len(chunk), step):
                session.add_audio(chunk[i:i + step])
                await asyncio.sleep(0.1)
            session.finished = True
            session.changed.set()
            await asyncio.wait_for(worker, 10)

        asyncio.run(feed())
        finals = [n for n, final in gpu.passes if final]
        self.assertGreaterEqual(len(finals), 3, gpu.passes)
        self.assertTrue(all(n <= 2.0 * S.RATE for n in finals), finals)
        self.assertEqual(sum(finals), session.offset)
        lines = [json.loads(frame) for frame in session.ws.sent if json.loads(frame).get("final")]
        self.assertTrue(lines[0].get("forced_cut"))
        self.assertFalse(lines[-1].get("forced_cut"))


class BuriedPause(unittest.TestCase):
    def test_a_pause_the_next_sentence_followed_before_a_slow_pass_ended_still_ends_the_line(self):
        gpu = WindowGPU(live_seconds=1.5)
        session = S.Session(Socket(), gpu, "he", [], live_interval=0.3)

        async def feed():
            worker = asyncio.create_task(session.run())
            for seconds, level in ((0.6, 0.0005), (1.5, 0.3), (1.0, 0.0005), (1.5, 0.3), (1.6, 0.0005)):
                chunk = pcm(seconds, level)
                step = int(0.1 * S.RATE) * 2
                for i in range(0, len(chunk), step):
                    session.add_audio(chunk[i:i + step])
                    await asyncio.sleep(0.1)
            session.finished = True
            session.changed.set()
            await asyncio.wait_for(worker, 10)

        asyncio.run(feed())
        finals = [n / S.RATE for n, final in gpu.passes if final]
        self.assertEqual(len(finals), 2, gpu.passes)
        self.assertTrue(2.1 <= finals[0] <= 3.1, finals)
        self.assertGreaterEqual(finals[1], 1.5, finals)
        self.assertFalse(any(json.loads(frame).get("forced_cut") for frame in session.ws.sent))


class RepeatGPU(SlowGPU):
    """Every pass comes back as a sentence written twice, which this server
    drops for its compression and the phone keeps (WhisperResultFilter)."""

    async def transcribe(self, audio, language, prompt, final, hotwords=None, gate=True, beam=None):
        self.passes.append((time.monotonic(), final))
        await asyncio.sleep(0.05)
        return "", None, [{"text": "one two three four five one two three four five",
                           "no_speech": 0.0, "logprob": -0.1, "compression": 2.9}]


class DroppedLivePass(unittest.TestCase):
    def test_a_live_pass_with_only_dropped_segments_still_reaches_the_phone(self):
        socket = Socket()
        session = S.Session(socket, RepeatGPU(live_seconds=0.05), "he", [], live_interval=0.3)

        async def feed():
            worker = asyncio.create_task(session.run())
            for seconds, level in ((0.6, 0.0005), (1.5, 0.3), (1.6, 0.0005)):
                chunk = pcm(seconds, level)
                step = int(0.1 * S.RATE) * 2
                for i in range(0, len(chunk), step):
                    session.add_audio(chunk[i:i + step])
                    await asyncio.sleep(0.1)
            session.finished = True
            session.changed.set()
            await asyncio.wait_for(worker, 5)

        asyncio.run(feed())
        live = [f for f in map(json.loads, socket.sent) if f["type"] == "text" and not f["final"]]
        self.assertTrue(live, socket.sent)
        self.assertEqual(live[0]["segments"][0]["compression"], 2.9)


class GoneSocket:
    remote_address = ("203.0.113.9", 4444)

    async def recv(self):
        raise S.websockets.ConnectionClosed()

    async def send(self, text):
        raise S.websockets.ConnectionClosed()


class HungUp(unittest.TestCase):
    def test_a_peer_that_hangs_up_before_the_hello_ends_quietly(self):
        asyncio.run(S.handle(GoneSocket(), None, "code", 1.0))


class HelloSocket:
    remote_address = ("203.0.113.9", 4444)

    def __init__(self, hello):
        self.hello = hello
        self.sent = []

    async def recv(self):
        return self.hello

    async def send(self, text):
        self.sent.append(text)


class WrongCode(unittest.TestCase):
    def test_the_refusal_never_repeats_either_code(self):
        guess = "guessed-code-123"
        ws = HelloSocket(S.json.dumps({"type": "hello", "token": guess}))
        with self.assertLogs(S.log, "WARNING"):
            asyncio.run(S.handle(ws, None, "real-code-456", 1.0))
        self.assertEqual(len(ws.sent), 1)
        self.assertIn("unauthorized", ws.sent[0])
        self.assertNotIn(guess, ws.sent[0])
        self.assertNotIn("real-code-456", ws.sent[0])

    def test_a_byte_order_mark_in_front_of_the_code_is_dropped_in_any_code_page(self):
        bom = b"\xef\xbb\xbf"
        for mark in ["\ufeff", bom.decode("cp862"), bom.decode("cp1252"), bom.decode("cp437")]:
            self.assertEqual(S.pairing_code(mark + "example-code-123\r\n"), "example-code-123")
        self.assertEqual(S.pairing_code("  example-code-123 "), "example-code-123")
        self.assertEqual(S.pairing_code(""), "")

    def test_a_guess_with_letters_outside_ascii_is_refused_too(self):
        ws = HelloSocket(S.json.dumps({"type": "hello", "token": "קוד-שגוי"}))
        with self.assertLogs(S.log, "WARNING"):
            asyncio.run(S.handle(ws, None, "real-code-456", 1.0))
        self.assertEqual(len(ws.sent), 1)
        self.assertIn("unauthorized", ws.sent[0])

    def test_a_guess_that_is_not_valid_text_is_refused_like_any_other(self):
        ws = HelloSocket('{"type": "hello", "token": "\\ud800"}')
        with self.assertLogs(S.log, "WARNING"):
            asyncio.run(S.handle(ws, None, "real-code-456", 1.0))
        self.assertEqual(len(ws.sent), 1)
        self.assertIn("unauthorized", ws.sent[0])


class SilentSocket:
    remote_address = ("203.0.113.9", 4444)

    def __init__(self):
        self.sent = []

    async def recv(self):
        await asyncio.Event().wait()

    async def send(self, text):
        self.sent.append(text)


class WaitingHellos(unittest.TestCase):
    def test_a_flood_of_silent_connections_lets_its_oldest_go_and_never_keeps_a_phone_out(self):
        async def flood():
            silent = [SilentSocket() for _ in range(S.MAX_WAITING_HELLOS)]
            waiting = [asyncio.create_task(S.handle(ws, None, "real-code-456", 1.0)) for ws in silent]
            await asyncio.sleep(0.01)
            self.assertEqual(len(S.waiting_hellos), S.MAX_WAITING_HELLOS)
            phone = HelloSocket(S.json.dumps({"type": "hello", "token": "wrong-code-789"}))
            await asyncio.wait_for(S.handle(phone, None, "real-code-456", 1.0), 1)
            self.assertIn("unauthorized", phone.sent[0])
            await asyncio.sleep(0.01)
            self.assertTrue(waiting[0].done(), "the oldest silent connection was let go")
            self.assertIn("bad_request", silent[0].sent[0])
            self.assertFalse(any(task.done() for task in waiting[1:]))
            self.assertLessEqual(len(S.waiting_hellos), S.MAX_WAITING_HELLOS)
            for task in waiting:
                task.cancel()
            await asyncio.gather(*waiting, return_exceptions=True)
            self.assertEqual(len(S.waiting_hellos), 0)

        with self.assertLogs(S.log, "WARNING"):
            asyncio.run(flood())


class OpenFiles(unittest.TestCase):
    def limits(self, soft, hard, refuse_above=None):
        asked = []

        def setrlimit(which, limits):
            if refuse_above is not None and limits[0] > refuse_above:
                raise ValueError("not allowed")
            asked.append(limits)

        fake = types.SimpleNamespace(RLIMIT_NOFILE=7, RLIM_INFINITY=-1, getrlimit=lambda which: (soft, hard),
                                     setrlimit=setrlimit)
        with mock.patch.object(S, "resource", fake):
            S.raise_open_file_limit()
        return asked

    def test_a_mac_keeping_256_open_files_asks_for_as_many_as_it_may(self):
        self.assertEqual(self.limits(256, 100_000), [(65_536, 100_000)])
        self.assertEqual(self.limits(256, 4_096), [(4_096, 4_096)])
        self.assertEqual(self.limits(256, -1), [(65_536, -1)])

    def test_a_mac_that_refuses_that_many_gets_the_most_it_allows(self):
        self.assertEqual(self.limits(256, -1, refuse_above=10_240), [(10_240, -1)])
        self.assertEqual(self.limits(256, -1, refuse_above=1_000), [])

    def test_a_limit_already_high_is_never_lowered(self):
        self.assertEqual(self.limits(524_288, 524_288), [])
        self.assertEqual(self.limits(-1, -1), [])

    def test_windows_without_the_module_is_left_alone(self):
        with mock.patch.object(S, "resource", None):
            S.raise_open_file_limit()


class BadHello(unittest.TestCase):
    def test_a_first_message_that_is_not_a_hello_is_told_why_before_the_line_closes(self):
        for first in ["not json", "[1, 2]", "null"]:
            ws = HelloSocket(first)
            asyncio.run(S.handle(ws, None, "real-code-456", 1.0))
            self.assertEqual(len(ws.sent), 1, first)
            self.assertIn("bad_request", ws.sent[0], first)


class WorkerEndings(unittest.TestCase):
    def test_a_phone_hanging_up_mid_send_is_not_a_failure(self):
        self.assertFalse(S.worker_failed(S.websockets.ConnectionClosed(None, None)))

    def test_a_real_error_still_counts(self):
        self.assertTrue(S.worker_failed(RuntimeError("CUDA failed")))

    def test_a_clean_finish_is_not_a_failure(self):
        self.assertFalse(S.worker_failed(None))


class ModelsThatWontLoad(unittest.TestCase):
    def test_the_log_says_why_and_the_restart_waits(self):
        from unittest import mock

        def broken(*args, **kwargs):
            raise RuntimeError("CUDA failed with error out of memory")

        with mock.patch.object(S, "Transcriber", broken), \
                mock.patch.object(S.time, "sleep") as sleep, \
                mock.patch.object(sys, "argv", ["ozen_server.py"]), \
                mock.patch.dict("os.environ", {"OZEN_TOKEN": "x"}), \
                self.assertLogs(S.log, "CRITICAL") as logged:
            with self.assertRaises(SystemExit):
                asyncio.run(S.main())
        sleep.assert_called_once_with(S.LOAD_RETRY_SECONDS)
        self.assertIn("out of memory", logged.output[0])
        self.assertIn("graphics card", logged.output[0])

    def test_models_that_load_but_fail_their_first_pass_wait_and_restart_the_same_way(self):
        from unittest import mock

        class FailsWarmUp:
            def __init__(self, *args, **kwargs):
                pass

            async def transcribe(self, *args, **kwargs):
                raise RuntimeError("CUBLAS_STATUS_NOT_SUPPORTED")

        with mock.patch.object(S, "Transcriber", FailsWarmUp), \
                mock.patch.object(S.time, "sleep") as sleep, \
                mock.patch.object(sys, "argv", ["ozen_server.py"]), \
                mock.patch.dict("os.environ", {"OZEN_TOKEN": "x"}), \
                self.assertLogs(S.log, "CRITICAL") as logged:
            with self.assertRaises(SystemExit) as stopped:
                asyncio.run(S.main())
        self.assertEqual(stopped.exception.code, 4)
        sleep.assert_called_once_with(S.LOAD_RETRY_SECONDS)
        self.assertIn("CUBLAS_STATUS_NOT_SUPPORTED", logged.output[0])


class CardShortOfMemory(unittest.TestCase):
    """A graphics card another program holds part of failed the float16
    load, and every phone used its own, weaker model instead."""

    def setUp(self):
        self.built = []
        self.passes = []
        patcher = mock.patch.object(S, "download_model", lambda name, local_files_only=False: name)
        patcher.start()
        self.addCleanup(patcher.stop)

    def card(self, room_for=("int8_float16",), full_at="load", only=None, error="CUDA failed with error out of memory"):
        """A WhisperModel on a card with room only for `room_for`; any other
        compute type runs out of memory at `full_at` ("load" or the first
        "pass"), for the model `only` names or for every model."""
        built, passes = self.built, self.passes

        def short(path, compute_type):
            return compute_type not in room_for and only in (None, path)

        class Whisper(Model):
            def __init__(self, path, device, compute_type):
                super().__init__()
                built.append((path, compute_type))
                self.path, self.compute_type = path, compute_type
                if full_at == "load" and short(path, compute_type):
                    raise RuntimeError(error)

            def transcribe(self, audio, **kw):
                passes.append((self.path, self.compute_type))
                if full_at == "pass" and short(self.path, self.compute_type):
                    raise RuntimeError(error)
                return super().transcribe(audio, **kw)

        return Whisper

    def args(self, **changes):
        values = dict(model="turbo", device="cuda", compute_type="float16", beam=5, context=False,
                      final_model="large", speech_gate=0.05, general_model="large-v3-turbo")
        values.update(changes)
        return types.SimpleNamespace(**values)

    def test_a_card_too_full_for_the_float16_models_gets_them_in_int8_float16(self):
        with mock.patch.object(S, "WhisperModel", self.card(only="large")), \
                self.assertLogs(S.log, "INFO") as logged:
            transcriber = S.load_models(self.args())
        self.assertEqual(transcriber.compute_type, "int8_float16")
        self.assertEqual(self.built, [("turbo", "float16"), ("large", "float16"),
                                      ("turbo", "int8_float16"), ("large", "int8_float16")])
        self.assertEqual((transcriber.model.compute_type, transcriber.final_model.compute_type),
                         ("int8_float16", "int8_float16"))
        self.assertEqual(self.passes, [("turbo", "int8_float16"), ("large", "int8_float16")])
        warning = [line for line in logged.output if line.startswith("WARNING")]
        self.assertEqual(len(warning), 1, logged.output)
        self.assertIn("out of memory", warning[0])
        self.assertIn("int8_float16", warning[0])
        self.assertIn("the speech models run in int8_float16", logged.output[-1])

    def test_models_that_run_out_of_memory_on_their_first_pass_are_loaded_again_smaller(self):
        with mock.patch.object(S, "WhisperModel", self.card(full_at="pass", only="large")), \
                self.assertLogs(S.log, "INFO"):
            transcriber = S.load_models(self.args())
        self.assertEqual(transcriber.compute_type, "int8_float16")
        self.assertEqual(self.passes, [("turbo", "float16"), ("large", "float16"),
                                       ("turbo", "int8_float16"), ("large", "int8_float16")])

    def test_the_float16_model_loaded_before_the_card_filled_is_gone_before_the_smaller_ones_load(self):
        Short = self.card(only="large")
        first, alive_at_retry = [], []

        class Whisper(Short):
            def __init__(self, path, device, compute_type):
                if compute_type == "int8_float16" and not alive_at_retry:
                    alive_at_retry.append(first[0]() is not None)
                self.held_in_a_cycle = self
                super().__init__(path, device, compute_type)
                if not first:
                    first.append(weakref.ref(self))

        gc.disable()
        self.addCleanup(gc.enable)
        with mock.patch.object(S, "WhisperModel", Whisper), self.assertLogs(S.log, "INFO"):
            S.load_models(self.args())
        self.assertEqual(alive_at_retry, [False], "the float16 model would keep its share of the card from the smaller load")

    def test_at_startup_too_the_float16_models_are_gone_before_the_smaller_ones_load(self):
        first, alive_at_retry = [], []

        class Models:
            def __init__(self):
                self.held_in_a_cycle = self

        async def load(compute_type):
            if compute_type == "int8_float16":
                alive_at_retry.append(first[0]() is not None)
                return "smaller"
            models = Models()
            first.append(weakref.ref(models))
            raise RuntimeError("CUDA failed with error out of memory")

        gc.disable()
        self.addCleanup(gc.enable)
        with self.assertLogs(S.log, "INFO"):
            self.assertEqual(asyncio.run(S.load_fitting_async(load, "cuda", "float16")), "smaller")
        self.assertEqual(alive_at_retry, [False])

    def test_a_failure_that_is_not_memory_is_not_loaded_again(self):
        with mock.patch.object(S, "WhisperModel", self.card(only="large", error="CUBLAS_STATUS_NOT_SUPPORTED")):
            with self.assertRaises(RuntimeError):
                S.load_models(self.args())
        self.assertEqual(self.built, [("turbo", "float16"), ("large", "float16")])

    def test_the_smaller_load_is_tried_once_and_its_failure_stands(self):
        with mock.patch.object(S, "WhisperModel", self.card(room_for=())), self.assertLogs(S.log, "WARNING"):
            with self.assertRaises(RuntimeError) as failed:
                S.load_models(self.args())
        self.assertIn("out of memory", str(failed.exception))
        self.assertEqual(self.built, [("turbo", "float16"), ("turbo", "int8_float16")])

    def test_models_already_in_int8_or_on_the_processor_are_not_switched(self):
        for device, compute_type in (("cuda", "int8_float16"), ("cuda", "int8"), ("cpu", "int8"), ("cpu", "float32")):
            self.built.clear()
            with mock.patch.object(S, "WhisperModel", self.card(room_for=())):
                with self.assertRaises(RuntimeError):
                    S.load_models(self.args(device=device, compute_type=compute_type))
            self.assertEqual(self.built, [("turbo", compute_type)], (device, compute_type))

    def test_a_card_with_room_keeps_float16_and_the_log_says_so(self):
        with mock.patch.object(S, "WhisperModel", self.card(room_for=("float16", "int8_float16"))), \
                self.assertLogs(S.log, "INFO") as logged:
            transcriber = S.load_models(self.args())
        self.assertEqual(transcriber.compute_type, "float16")
        self.assertEqual(self.built, [("turbo", "float16"), ("large", "float16")])
        self.assertEqual([line for line in logged.output if "float16" in line],
                         ["INFO:ozen:the speech models run in float16"])

    def test_the_readme_quotes_the_line_the_log_shows_for_the_smaller_models(self):
        with mock.patch.object(S, "WhisperModel", self.card()), self.assertLogs(S.log, "INFO") as logged:
            S.load_models(self.args(final_model=""))
        line = logged.output[-1].split(":", 2)[2]
        with open(os.path.join(os.path.dirname(os.path.abspath(S.__file__)), "README.md"), encoding="utf-8") as f:
            readme = " ".join(f.read().split())
        self.assertIn(f'the log says "{line}"', readme)

    def test_the_general_model_for_other_languages_gets_the_smaller_type_too(self):
        with mock.patch.object(S, "WhisperModel", self.card()), self.assertLogs(S.log, "INFO"):
            transcriber = S.load_general(self.args())
        self.assertEqual(transcriber.compute_type, "int8_float16")
        self.assertEqual(self.built, [("large-v3-turbo", "float16"), ("large-v3-turbo", "int8_float16")])

    def test_at_startup_a_card_too_full_for_float16_serves_the_models_in_int8_float16(self):
        for full_at in ("load", "pass"):
            self.built.clear()
            self.passes.clear()
            served = []

            async def serve(args, transcriber, *rest):
                served.append(transcriber)

            with mock.patch.object(S, "WhisperModel", self.card(full_at=full_at, only="large")), \
                    mock.patch.object(S, "serve", serve), \
                    mock.patch.object(S, "setup_logging", lambda: None), \
                    mock.patch.object(S.time, "sleep") as sleep, \
                    mock.patch.object(sys, "argv", ["ozen_server.py", "--final-model", "large"]), \
                    mock.patch.dict("os.environ", {"OZEN_TOKEN": "x"}), \
                    self.assertLogs(S.log, "INFO") as logged:
                asyncio.run(S.main())
            sleep.assert_not_called()
            self.assertEqual(len(served), 1, full_at)
            self.assertEqual(served[0].compute_type, "int8_float16", full_at)
            self.assertEqual(self.built[0], ("ivrit-ai/whisper-large-v3-turbo-ct2", "float16"), full_at)
            self.assertEqual(self.passes[-2:], [("ivrit-ai/whisper-large-v3-turbo-ct2", "int8_float16"),
                                                ("large", "int8_float16")], full_at)
            self.assertTrue(any("the speech models run in int8_float16" in line for line in logged.output), logged.output)


class Listening(Exception):
    pass


class Startup(unittest.TestCase):
    """What main() makes of its command line, up to where it would listen."""

    def test_existing_short_code_still_starts_with_a_warning(self):
        with self.assertLogs(S.log, "WARNING") as logged:
            self.start()
        self.assertTrue(any("16 characters" in entry for entry in logged.output))

    def test_both_ports_leave_out_the_server_header(self):
        self.start(listening=True)
        for options in self.all_serve_options:
            self.assertIsNone(options.get("server_header", "default"))

    tls_failure = None

    def start(self, *argv, listening=False):
        made, cleaners = [], []
        self.warmed = warmed = []
        self.warm_languages = languages = []
        self.served = served = []
        self.serve_options = options = {}
        self.all_serve_options = all_options = []
        self.order = order = []

        class Warm:
            name = "model"

            def __init__(self, *args):
                made.append(args)
                order.append("models")

            async def transcribe(self, audio, language, prompt, final, **kwargs):
                warmed.append((final, kwargs.get("gate", True)))
                languages.append(language)
                return "", None, []

        class Serve:
            def __init__(self, *args, **kwargs):
                served.append(args)
                all_options.append(kwargs)
                if len(served) == 1:
                    options.update(kwargs)

            async def __aenter__(self):
                if not listening:
                    raise Listening()
                return self

            async def __aexit__(self, *exc):
                return False

        enhance = types.ModuleType("enhance")
        enhance.StreamingEnhancer = lambda path, mix: cleaners.append(mix)
        self.tls_context = mock.Mock(return_value="the tls context", side_effect=self.tls_failure)
        with mock.patch.object(S, "Transcriber", Warm), \
                mock.patch.object(S, "tls_context", self.tls_context, create=True), \
                mock.patch.object(S, "setup_logging", lambda: order.append("log")), \
                mock.patch.object(S.websockets, "serve", Serve, create=True), \
                mock.patch.dict(sys.modules, {"enhance": enhance}), \
                mock.patch.object(sys, "argv", ["ozen_server.py", *argv]), \
                mock.patch.dict("os.environ", {"OZEN_TOKEN": "x"}):
            if listening:
                with self.assertRaises(asyncio.TimeoutError):
                    asyncio.run(asyncio.wait_for(S.main(), 0.3))
            else:
                with self.assertRaises(Listening):
                    asyncio.run(S.main())
        return made, cleaners

    def test_the_finished_line_model_on_the_command_line_is_the_one_loaded(self):
        made, _ = self.start("--final-model", "ivrit-ai/whisper-large-v3-ct2")
        self.assertEqual(made[0][5], "ivrit-ai/whisper-large-v3-ct2")
        made, _ = self.start()
        self.assertIsNone(made[0][5])

    def test_with_no_options_it_listens_where_the_phone_looks_with_the_measured_settings(self):
        made, _ = self.start()
        port = re.search(r"static let defaultPort = (\d+)", swift_source("OzenKit", "HomeServer.swift")).group(1)
        self.assertEqual(self.served[0][1:3], ("0.0.0.0", int(port)))
        self.assertEqual((made[0][3], made[0][6]), (5, 0.05))
        self.assertEqual(self.serve_options,
                         {"max_size": 2 ** 22, "compression": None, "max_queue": 1, "server_header": None,
                          "ping_interval": 10, "ping_timeout": 20})

    def test_the_encrypted_home_port_serves_the_same_handler_next_to_the_plain_one(self):
        self.start(listening=True)
        self.assertEqual([call[1:3] for call in self.served], [("0.0.0.0", 8765), ("0.0.0.0", 8766)])
        self.assertEqual(self.all_serve_options[1],
                         {"max_size": 2 ** 22, "compression": None, "max_queue": 1, "server_header": None,
                          "ping_interval": 10, "ping_timeout": 20, "ssl": "the tls context"})
        with mock.patch.object(S, "handle") as handle:
            self.served[1][0]("phone")
        self.assertEqual(handle.call_args.args[0], "phone")
        self.tls_context.assert_called_once_with(os.path.dirname(os.path.abspath(S.__file__)))

    def test_the_encrypted_port_and_its_certificate_folder_follow_the_command_line(self):
        self.start("--tls-port", "9100", "--host", "127.0.0.1", "--cert-dir", "/etc/ozen", listening=True)
        self.assertEqual([call[1:3] for call in self.served], [("127.0.0.1", 8765), ("127.0.0.1", 9100)])
        self.tls_context.assert_called_once_with("/etc/ozen")

    def test_tls_port_zero_turns_the_encrypted_port_off(self):
        self.start("--tls-port", "0", listening=True)
        self.assertEqual(len(self.served), 1)
        self.tls_context.assert_not_called()

    def test_a_computer_that_cannot_make_the_certificate_still_serves_the_plain_port_and_says_why(self):
        self.tls_failure = ImportError("No module named 'cryptography'")
        with self.assertLogs(S.log, "WARNING") as logged:
            self.start(listening=True)
        self.assertEqual(len(self.served), 1)
        self.assertTrue(any("cryptography" in line and "8766" in line for line in logged.output), logged.output)

    def test_the_readme_gives_the_beam_gate_and_port_it_starts_with(self):
        made, _ = self.start()
        with open(os.path.join(os.path.dirname(os.path.abspath(S.__file__)), "README.md"), encoding="utf-8") as f:
            readme = " ".join(f.read().split())
        self.assertIn(f"Finished lines are written with beam {made[0][3]} (`--beam`), live words with beam 1", readme)
        self.assertIn(f"(under {round(made[0][6] * 100)}% of it,", readme)
        port = self.served[0][2]
        self.assertIn(f"to any port {port} proto tcp", readme)
        self.assertIn(f"`tailscale funnel --bg {port}`", readme)
        self.assertIn(f"try_server.py ws://localhost:{port} ", readme)

    def test_the_live_interval_on_the_command_line_reaches_every_connection(self):
        for argv, interval in [(["--live-interval", "0.5"], 0.5), ([], 0.3)]:
            self.start(*argv)
            with mock.patch.object(S, "handle") as handle:
                self.served[0][0]("phone")
            self.assertEqual(handle.call_args.args[0], "phone")
            self.assertEqual(handle.call_args.args[3], interval, argv)

    def test_once_listening_the_server_stays_up_instead_of_ending(self):
        self.start("--tls-port", "0", listening=True)
        self.assertEqual(len(self.served), 1)

    def test_running_the_file_starts_the_server(self):
        environ = {key: value for key, value in os.environ.items() if key != "OZEN_TOKEN"}
        with mock.patch.object(sys, "argv", ["ozen_server.py"]), mock.patch.dict("os.environ", environ, clear=True):
            with self.assertRaises(SystemExit) as stopped:
                runpy.run_path(S.__file__, run_name="__main__")
        self.assertIn("OZEN_TOKEN", str(stopped.exception.code))

    def test_the_log_is_set_up_before_the_models_load(self):
        self.start()
        self.assertEqual(self.order, ["log", "models"])

    def test_both_models_are_warmed_past_the_voice_gate_before_listening(self):
        self.start("--final-model", "ivrit-ai/whisper-large-v3-ct2")
        self.assertEqual(self.warmed, [(False, False), (True, False)])
        self.assertEqual(self.warm_languages, ["he", "he"])

    def test_the_audio_cleaner_is_loaded_only_when_its_mix_is_above_zero(self):
        self.assertEqual(self.start()[1], [])
        self.assertEqual(self.start("--enhance-mix", "0.3")[1], [0.3])
        self.assertEqual(self.start("--enhance-mix", "0.3", "--unload-after", "15")[1], [0.3])

    def test_with_unload_after_nothing_loads_before_a_phone_connects(self):
        made, _ = self.start("--unload-after", "15")
        self.assertEqual(made, [])
        self.assertEqual(self.warmed, [])
        self.assertEqual(len(self.served), 1)
        with mock.patch.object(S, "handle") as handle:
            self.served[0][0]("phone")
        models = handle.call_args.args[1]
        self.assertIsInstance(models, S.OnDemandTranscriber)
        self.assertEqual(models.unload_after, 15 * 60)
        self.assertEqual((models.name, models.beam, models.context), ("ivrit-ai/whisper-large-v3-turbo-ct2", 5, False))
        self.start("--unload-after", "15", "--context")
        with mock.patch.object(S, "handle") as handle:
            self.served[0][0]("phone")
        self.assertTrue(handle.call_args.args[1].context)


class LoadedGPU:
    """What a load hands back: a Transcriber stand-in that answers at once."""
    name = "loaded"
    beam = 5

    def __init__(self):
        self.lock = asyncio.Lock()
        self.passes = 0

    @staticmethod
    def count_tokens(text):
        return len(text.split())

    async def transcribe(self, audio, language, prompt, final, hotwords=None, gate=True, beam=None):
        async with self.lock:
            self.passes += 1
            return "shalom", 0.9, []


class OnDemand(unittest.TestCase):
    """--unload-after: the models load when a phone needs them and leave the
    graphics card after the given idle time, so a home computer that also
    runs other things only gives the card to Ozen while it captions."""

    def models(self, unload_after=600, load=None):
        self.now = 1000.0
        self.loads = []

        def default_load():
            self.loads.append(time.monotonic())
            return LoadedGPU()

        models = S.OnDemandTranscriber(load or default_load, "turbo", 5, unload_after, clock=lambda: self.now)
        return models

    def caption(self, models):
        return asyncio.run(models.transcribe(np.zeros(1600, dtype=np.float32), "he", None, True))

    def test_nothing_loads_until_a_phone_needs_it_and_then_only_once(self):
        models = self.models()
        self.assertEqual(self.loads, [])
        self.assertEqual(models.name, "turbo")
        with self.assertLogs(S.log, "INFO"):
            self.assertEqual(self.caption(models)[0], "shalom")
        self.caption(models)
        self.assertEqual(len(self.loads), 1)

    def test_two_phones_at_once_share_one_load(self):
        started = threading.Event()
        release = threading.Event()

        def slow_load():
            self.loads.append(1)
            started.set()
            release.wait(5)
            return LoadedGPU()

        models = self.models(load=slow_load)

        async def two():
            first = asyncio.ensure_future(models.transcribe(np.zeros(1600, dtype=np.float32), "he", None, False))
            second = asyncio.ensure_future(models.transcribe(np.zeros(1600, dtype=np.float32), "he", None, True))
            await asyncio.to_thread(started.wait, 5)
            release.set()
            return await asyncio.gather(first, second)

        with self.assertLogs(S.log, "INFO"):
            results = asyncio.run(two())
        self.assertEqual([text for text, _, _ in results], ["shalom", "shalom"])
        self.assertEqual(self.loads, [1])

    def test_a_phone_saying_hello_starts_the_load_before_any_sound(self):
        models = self.models()

        async def hello():
            models.opened()
            await asyncio.wait_for(models.prepare(), 5)

        with self.assertLogs(S.log, "INFO"):
            asyncio.run(hello())
        self.assertEqual(len(self.loads), 1)

    def test_the_models_leave_the_card_after_the_idle_time_and_come_back_when_needed(self):
        models = self.models(unload_after=600)
        with self.assertLogs(S.log, "INFO") as logged:
            self.caption(models)
            self.now += 599
            self.assertFalse(models.unload_if_idle())
            self.now += 1
            self.assertTrue(models.unload_if_idle())
            self.assertFalse(models.unload_if_idle())
            self.caption(models)
        self.assertEqual(len(self.loads), 2)
        self.assertTrue(any("unloaded" in line for line in logged.output), logged.output)

    def test_a_phone_still_connected_keeps_the_models_however_quiet_it_is(self):
        models = self.models(unload_after=600)
        with self.assertLogs(S.log, "INFO"):
            models.opened()
            self.caption(models)
            self.now += 3600
            self.assertFalse(models.unload_if_idle())
            models.closed()
            self.assertFalse(models.unload_if_idle())
            self.now += 600
            self.assertTrue(models.unload_if_idle())

    def test_models_that_are_not_loaded_have_nothing_to_unload(self):
        models = self.models()
        self.now += 10_000
        self.assertFalse(models.unload_if_idle())

    def test_a_load_that_fails_reaches_the_phone_and_the_next_phone_tries_again(self):
        attempts = []

        def flaky_load():
            attempts.append(1)
            if len(attempts) == 1:
                raise RuntimeError("CUDA out of memory")
            return LoadedGPU()

        models = self.models(load=flaky_load)
        with self.assertLogs(S.log, "INFO") as logged:
            with self.assertRaises(RuntimeError):
                self.caption(models)
            self.assertEqual(self.caption(models)[0], "shalom")
        self.assertEqual(len(attempts), 2)
        self.assertTrue(any("CUDA out of memory" in line for line in logged.output), logged.output)

    def test_a_load_that_fails_leaves_nothing_it_built_on_the_card(self):
        built = []

        class HalfLoaded:
            pass

        def load_until_the_card_is_full():
            first_model = HalfLoaded()
            built.append(weakref.ref(first_model))
            raise RuntimeError("CUDA failed with error out of memory")

        models = self.models(load=load_until_the_card_is_full)
        gc.disable()
        self.addCleanup(gc.enable)
        with self.assertLogs(S.log, "INFO"):
            try:
                self.caption(models)
            except RuntimeError:
                pass
        self.assertIsNone(built[0](), "a half-built model would hold its share of the card until Python's cycle sweep")

    def test_names_are_counted_with_the_loaded_tokenizer_and_roughly_before(self):
        models = self.models()
        self.assertEqual(models.count_tokens("Noa Itai Dana Avi"), len("Noa Itai Dana Avi") // 2)
        with self.assertLogs(S.log, "INFO"):
            self.caption(models)
        self.assertEqual(models.count_tokens("Noa Itai Dana Avi"), 4)

    def test_the_phone_hears_ready_at_once_and_its_hello_starts_the_load(self):
        began = threading.Event()
        release = threading.Event()
        loaded = []

        def slow_load():
            began.set()
            release.wait(5)
            loaded.append(1)
            return LoadedGPU()

        models = self.models(load=slow_load)
        ws = PhoneSocket({"type": "hello", "token": "example-code-123", "purpose": "captions"}, [json.dumps({"type": "end"})])

        async def connect():
            await asyncio.wait_for(S.handle(ws, models, "example-code-123", 1.0), 5)
            ready_before_load = [json.loads(text)["type"] for text in ws.sent] == ["ready"] and not loaded
            started_by_the_hello = await asyncio.to_thread(began.wait, 2)
            release.set()
            await asyncio.wait_for(models.loaded(), 5)
            return ready_before_load, started_by_the_hello

        with self.assertLogs(S.log, "INFO"):
            self.assertEqual(asyncio.run(connect()), (True, True))
        self.assertEqual(json.loads(ws.sent[0])["model"], "turbo")
        self.assertEqual(loaded, [1])
        self.assertEqual(models.connections, 0)

    def test_a_phone_that_only_checks_or_sends_a_report_leaves_the_card_alone(self):
        models = self.models()
        for purpose, messages in (("check", []), ("report", [json.dumps({"type": "report", "text": "a"})])):
            ws = PhoneSocket({"type": "hello", "token": "example-code-123", "purpose": purpose}, messages)
            with tempfile.TemporaryDirectory() as reports, mock.patch.object(S, "REPORTS_DIR", reports), \
                    self.assertLogs(S.log, "INFO"):
                asyncio.run(asyncio.wait_for(S.handle(ws, models, "example-code-123", 1.0), 5))
            self.assertEqual(json.loads(ws.sent[0]), {"type": "ready", "model": "turbo", "version": S.PROTOCOL_VERSION, "server": S.SERVER_RELEASE})
            self.assertEqual((self.loads, models._loading, models.connections), ([], None, 0), purpose)
        self.assertEqual(json.loads(ws.sent[1])["type"], "report_saved")

    def test_ready_says_which_release_the_computer_runs(self):
        ws = PhoneSocket({"type": "hello", "token": "example-code-123", "purpose": "check"}, [])
        with mock.patch.object(S, "SERVER_RELEASE", "v0.4.130"), self.assertLogs(S.log, "INFO"):
            asyncio.run(asyncio.wait_for(S.handle(ws, self.models(), "example-code-123", 1.0), 5))
        self.assertEqual(json.loads(ws.sent[0])["server"], "v0.4.130")

    def test_a_phone_that_only_checks_or_sends_a_report_builds_no_audio_cleaner(self):
        models = self.models()
        for purpose, messages in (("check", []), ("report", [json.dumps({"type": "report", "text": "a"})])):
            built = []
            ws = PhoneSocket({"type": "hello", "token": "example-code-123", "purpose": purpose}, messages)
            with tempfile.TemporaryDirectory() as reports, mock.patch.object(S, "REPORTS_DIR", reports), \
                    self.assertLogs(S.log, "INFO"):
                asyncio.run(asyncio.wait_for(S.handle(ws, models, "example-code-123", 1.0, lambda: built.append(1)), 5))
            self.assertEqual(json.loads(ws.sent[0])["type"], "ready", purpose)
            self.assertEqual(built, [], purpose)

    def test_a_captions_phone_still_gets_an_audio_cleaner(self):
        built = []
        ws = PhoneSocket({"type": "hello", "token": "example-code-123"}, [json.dumps({"type": "end"})])
        with self.assertLogs(S.log, "INFO"):
            asyncio.run(asyncio.wait_for(S.handle(ws, self.models(), "example-code-123", 1.0, lambda: built.append(1)), 5))
        self.assertEqual(built, [1])

    def test_the_stand_in_offers_everything_a_session_reads_from_the_models(self):
        with open(S.__file__, encoding="utf-8") as f:
            source = f.read()
        session = source[source.index("class Session:"):source.index("def report_order(")]
        used = set(re.findall(r"self\.t\.(\w+)", session))
        self.assertIn("transcribe", used)
        models = self.models()
        for name in used:
            self.assertTrue(hasattr(models, name), name)

    def test_a_whole_captions_session_runs_through_the_models_loaded_for_it(self):
        models = self.models()
        ws = PhoneSocket({"type": "hello", "token": "example-code-123"}, [*speech_frames(1.5), json.dumps({"type": "end"})])
        with self.assertLogs(S.log, "INFO"):
            asyncio.run(asyncio.wait_for(S.handle(ws, models, "example-code-123", 1.0), 5))
        sent = [json.loads(text) for text in ws.sent]
        self.assertEqual(sent[0]["type"], "ready")
        self.assertIn("shalom", [frame.get("text") for frame in sent if frame["type"] == "text" and frame["final"]])
        self.assertIsNone(ws.closed)
        self.assertEqual(len(self.loads), 1)

    def test_models_loaded_for_a_phone_are_warmed_past_the_voice_gate_like_at_startup(self):
        runs = []

        class Built:
            def __init__(self, *args):
                self.args = args

            def _run(self, audio, language, prompt, final, hotwords=None, gate=True, beam=None):
                runs.append((language, final, gate))

        args = types.SimpleNamespace(model="turbo", device="cuda", compute_type="float16", beam=5, context=False,
                                     final_model="ivrit-ai/whisper-large-v3-ct2", speech_gate=0.05)
        with mock.patch.object(S, "Transcriber", Built):
            built = S.load_models(args)
        self.assertEqual(built.args, ("turbo", "cuda", "float16", 5, False, "ivrit-ai/whisper-large-v3-ct2", 0.05))
        self.assertEqual(runs, [("he", False, False), ("he", True, False)])


class PromptBudget(unittest.TestCase):
    def test_the_names_at_the_top_are_the_ones_kept(self):
        terms = [f"name{i}" for i in range(100)]
        kept = S.front_terms(terms, lambda text: len(text.split()), 10)
        self.assertEqual(kept, terms[:10])

    def test_the_budget_is_spent_on_exactly_the_prompt_the_session_sends(self):
        class Chars:
            context = False
            count_tokens = staticmethod(len)

        prompt = S.Session(Socket(), Chars(), "he", ["Noa", "Itai"], live_interval=0.3).prompt()
        self.assertEqual(S.front_terms(["Noa", "Itai"], len, len(prompt)), ["Noa", "Itai"])
        self.assertEqual(S.front_terms(["Noa", "Itai"], len, len(prompt) - 1), ["Noa"])

    def test_names_are_counted_with_the_models_own_tokenizer_without_special_tokens(self):
        class Tokenizer:
            def encode(self, text, add_special_tokens=True):
                return types.SimpleNamespace(ids=([0] if add_special_tokens else []) + text.split())

        class Model:
            hf_tokenizer = Tokenizer()

        with mock.patch.object(S, "download_model", lambda name, local_files_only=False: name), \
                mock.patch.object(S, "WhisperModel", lambda path, device, compute_type: Model()):
            t = S.Transcriber("live", "cuda", "int8_float16", 5, 0)
        self.assertEqual(t.count_tokens("Noa, Itai, Dana."), 3)

    def test_with_context_on_the_first_line_has_no_line_before_it_to_send(self):
        class Context:
            context = True
            count_tokens = staticmethod(len)

        session = S.Session(Socket(), Context(), "he", [], live_interval=0.3)
        self.assertIsNone(session.prompt())
        session.previous_text = "the doctor comes at ten"
        self.assertEqual(session.prompt(), "the doctor comes at ten")
        session.vocabulary = ["Noa", "Itai"]
        self.assertEqual(session.prompt(), "Noa, Itai. the doctor comes at ten")

    def test_a_short_list_is_kept_whole(self):
        self.assertEqual(S.front_terms(["a", "b"], lambda text: len(text), 200), ["a", "b"])

    def test_a_long_names_list_leaves_the_caption_half_of_the_context(self):
        # Prompt and hotwords share Whisper's 448 tokens with the caption; a
        # 60-name list filled 422 of them and cut 98 of 120 short sentences.
        class Tokens:
            context = False

            @staticmethod
            def count_tokens(text):
                return len(text.split())

        names = [f"name{i}" for i in range(300)]
        session = S.Session(Socket(), Tokens(), "he", names, live_interval=0.3)
        prompt, hotwords = session.prompt(), session.hotwords()
        self.assertTrue(hotwords.startswith("name0, name1,"))
        self.assertTrue(prompt.startswith("name0, name1,"))
        self.assertLessEqual(Tokens.count_tokens(prompt) + Tokens.count_tokens(" " + hotwords), 448 - 224)

    def test_no_names_sends_no_prompt_and_no_hotwords(self):
        session = S.Session(Socket(), SlowGPU(0.1), "he", [], live_interval=0.3)
        self.assertIsNone(session.prompt())
        self.assertIsNone(session.hotwords())


class LogFileRotation(unittest.TestCase):
    def setUp(self):
        self.root = logging.getLogger()
        self.saved = self.root.level, list(self.root.handlers)
        self.library_level = logging.getLogger("faster_whisper").level
        self.dir = tempfile.mkdtemp()
        self.path = os.path.join(self.dir, "server.log")

    def tearDown(self):
        for handler in list(self.root.handlers):
            if handler not in self.saved[1]:
                self.root.removeHandler(handler)
                handler.close()
        for handler in self.saved[1]:
            if handler not in self.root.handlers:
                self.root.addHandler(handler)
        self.root.setLevel(self.saved[0])
        logging.getLogger("faster_whisper").setLevel(self.library_level)
        shutil.rmtree(self.dir, ignore_errors=True)

    def test_the_log_file_rolls_over_by_size_and_keeps_a_bounded_number_of_files(self):
        S.setup_logging(self.path, max_bytes=2000, backups=2)
        for number in range(400):
            S.log.info("line %d with some padding to fill the file up", number)
        names = sorted(os.listdir(self.dir))
        self.assertEqual(names, ["server.log", "server.log.1", "server.log.2"])
        for name in names:
            self.assertLessEqual(os.path.getsize(os.path.join(self.dir, name)), 2200)
        with open(self.path) as f:
            self.assertIn("line 399", f.read())

    @unittest.skipIf(os.name == "nt", "Windows keeps the folder's own permissions")
    def test_every_log_file_stays_readable_by_the_owner_only_after_rolling_over(self):
        self.addCleanup(os.umask, os.umask(0o022))
        with open(self.path, "w"):
            pass
        os.chmod(self.path, 0o644)
        S.setup_logging(self.path, max_bytes=200, backups=2)
        for number in range(40):
            S.log.info("line %d with some padding to fill the file up", number)
        modes = {name: os.stat(os.path.join(self.dir, name)).st_mode & 0o777 for name in os.listdir(self.dir)}
        self.assertEqual(modes, {"server.log": 0o600, "server.log.1": 0o600, "server.log.2": 0o600})

    def test_without_a_log_file_nothing_is_written_to_disk(self):
        S.setup_logging()
        S.log.info("hello")
        self.assertEqual(os.listdir(self.dir), [])
        self.assertFalse(any(isinstance(h, logging.handlers.RotatingFileHandler) for h in self.root.handlers))

    def test_a_log_file_replaces_the_console_handler_so_lines_are_not_doubled(self):
        for handler in list(self.root.handlers):
            self.root.removeHandler(handler)
        self.root.addHandler(logging.StreamHandler())
        S.setup_logging(self.path)
        kinds = [type(h) for h in self.root.handlers]
        self.assertEqual(kinds, [S.OwnerOnlyRotatingFileHandler])

    def test_the_default_size_is_about_five_megabytes_and_three_files(self):
        S.setup_logging(self.path)
        handler = next(h for h in self.root.handlers if isinstance(h, logging.handlers.RotatingFileHandler))
        self.assertEqual((handler.maxBytes, handler.backupCount), (5_000_000, 2))

    def log_calls_with_transcript_text(self, source):
        import ast
        risky = {"text", "line", "transcript", "caption", "captions", "words", "segments", "reply", "final",
                 "partial"}
        found = []
        for node in ast.walk(ast.parse(source)):
            if isinstance(node, ast.Call) and isinstance(node.func, ast.Attribute) \
                    and isinstance(node.func.value, ast.Name) and node.func.value.id == "log":
                parts = [n for arg in node.args + [k.value for k in node.keywords] for n in ast.walk(arg)]
                names = {n.id for n in parts if isinstance(n, ast.Name)}
                names |= {n.attr for n in parts if isinstance(n, ast.Attribute)}
                names |= {n.slice.value for n in parts
                          if isinstance(n, ast.Subscript) and isinstance(n.slice, ast.Constant)}
                if names & risky:
                    found.append((node.lineno, sorted(names & risky, key=str)))
        return found

    def test_the_servers_own_log_calls_never_format_transcript_text(self):
        with open(S.__file__, encoding="utf-8") as f:
            self.assertEqual(self.log_calls_with_transcript_text(f.read()), [])

    def test_the_transcript_check_sees_every_way_of_putting_text_in_a_log_line(self):
        for call in ['log.info(f"{transcript}")', 'log.info("%s" % text)', 'log.info("{}".format(caption))',
                     'log.info(text)', 'log.info("heard " + line)', 'log.info("%s", result.text)',
                     'log.info("%s", reply["segments"])']:
            self.assertTrue(self.log_calls_with_transcript_text(call), call)
        self.assertEqual(self.log_calls_with_transcript_text('log.info("session from %s", peer)'), [])


class LaunchScripts(unittest.TestCase):
    def test_new_pairing_codes_need_sixteen_characters(self):
        text = self.script("setup.sh")
        start = text.index('code_file="$home_dir/pairing-code"')
        snippet = text[start:text.index('chmod 600 "$code_file"', start)]
        with tempfile.TemporaryDirectory() as home:
            result = subprocess.run(["bash", "-c", "set -euo pipefail\nshort() { echo abcd; }\n" + snippet],
                                    env=dict(os.environ, home_dir=home, token_python="short"),
                                    capture_output=True, text=True, timeout=5)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("16", result.stderr)
            self.assertFalse(os.path.exists(os.path.join(home, "pairing-code")))

    def script(self, name):
        with open(os.path.join(os.path.dirname(os.path.abspath(__file__)), name), encoding="utf-8") as f:
            return f.read()

    def run_loop(self, runs, err_bytes=0, more_stubs=None, code="x\n"):
        home = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, home, True)
        body = self.script("setup.sh").split('cat > "$home_dir/run.sh" <<RUN\n')[1].split("\nRUN\n")[0]
        env = dict(os.environ, home_dir=home, defaults="", cache_exports="", cpu="1")
        generated = subprocess.run(["bash", "-c", "cat <<RUN\n" + body + "\nRUN\n"], env=env, check=True,
                                   capture_output=True, text=True).stdout
        stubs = {
            "date": '#!/bin/sh\ncat clock\n',
            "sleep": '#!/bin/sh\necho "$1" >> delays\n',
            "venv/bin/python": '#!/bin/sh\nread -r lasted status < runs\nsed -i 1d runs\n'
                               'echo $(($(cat clock) + lasted)) > clock\nexit "$status"\n',
        }
        stubs.update(more_stubs or {})
        os.makedirs(os.path.join(home, "venv", "bin"))
        for name, text in stubs.items():
            path = os.path.join(home, name)
            with open(path, "w") as f:
                f.write(text)
            os.chmod(path, 0o755)
        files = {"run.sh": generated, "clock": "1000\n", "pairing-code": code,
                 "runs": "".join(f"{lasted} {status}\n" for lasted, status in runs), "server.err": "e" * err_bytes}
        for name, text in files.items():
            if text is None:
                continue
            with open(os.path.join(home, name), "w", encoding="utf-8", newline="") as f:
                f.write(text)
        with open(os.path.join(home, "server.err"), "a") as err:
            done = subprocess.run(["bash", os.path.join(home, "run.sh")], stderr=err, timeout=60,
                                  env=dict(os.environ, PATH=home + os.pathsep + os.environ["PATH"]))
        return home, done.returncode

    def read(self, home, name):
        with open(os.path.join(home, name), encoding="utf-8", newline="") as f:
            return f.read()

    @unittest.skipUnless(sys.platform.startswith("linux"), "run.sh is the Linux launcher")
    def test_restarts_wait_longer_each_time_up_to_five_minutes_and_start_over_after_a_long_run(self):
        home, status = self.run_loop([(1, 3)] * 8 + [(700, 4), (1, 3), (1, 0)])
        self.assertEqual(status, 0)
        self.assertEqual(self.read(home, "delays").split(),
                         ["5", "10", "20", "40", "80", "160", "300", "300", "5", "10"])

    @unittest.skipUnless(sys.platform.startswith("linux"), "run.sh is the Linux launcher")
    def test_a_taken_port_is_retried_with_the_same_growing_wait_and_its_own_message(self):
        home, status = self.run_loop([(1, 5)] * 3 + [(1, 0)])
        self.assertEqual(status, 0)
        self.assertEqual(self.read(home, "delays").split(), ["5", "10", "20"])
        err = self.read(home, "server.err")
        self.assertIn("another program is using its port", err)
        self.assertNotIn("graphics card", err)

    @unittest.skipUnless(sys.platform.startswith("linux"), "run.sh is the Linux launcher")
    def test_a_crash_is_restarted_with_the_growing_wait_and_its_own_message(self):
        for crash in (1, 134, 137, 139):
            with self.subTest(status=crash):
                home, status = self.run_loop([(1, crash), (1, crash), (1, 0)])
                self.assertEqual(status, 0)
                self.assertEqual(self.read(home, "delays").split(), ["5", "10"])
                err = self.read(home, "server.err")
                self.assertIn(f"stopped unexpectedly (exit status {crash})", err)
                self.assertNotIn("graphics card", err)

    @unittest.skipUnless(sys.platform.startswith("linux"), "run.sh is the Linux launcher")
    def test_a_clean_stop_a_stop_signal_or_a_usage_error_ends_the_launcher(self):
        for ending in (0, 2, 126, 127, 129, 130, 143):
            with self.subTest(status=ending):
                home, status = self.run_loop([(1, ending), (1, 0)])
                self.assertEqual(status, ending)
                self.assertFalse(os.path.exists(os.path.join(home, "delays")))
                self.assertEqual(self.read(home, "runs"), "1 0\n")

    @unittest.skipUnless(sys.platform.startswith("linux"), "run.sh is the Linux launcher")
    def test_a_pairing_code_file_the_server_would_read_as_empty_ends_the_launcher_with_a_usage_error(self):
        for code in ("", "\n", "  \r\n", "\ufeff", "\ufeff\r\n", "\u05e9\u05dc\u05d5\u05dd\n", "\x7f\n"):
            with self.subTest(code=code):
                home, status = self.run_loop([(1, 1), (1, 0)], code=code)
                self.assertEqual(status, 2)
                self.assertEqual(self.read(home, "runs"), "1 1\n1 0\n")
                self.assertIn("pairing-code is empty", self.read(home, "server.err"))

    @unittest.skipUnless(sys.platform.startswith("linux"), "run.sh is the Linux launcher")
    def test_a_pairing_code_with_a_byte_order_mark_or_windows_line_ending_still_starts_the_server(self):
        for code in ("\ufeffx\r\n", "x\r\n", "\ufeffx"):
            with self.subTest(code=code):
                home, status = self.run_loop([(1, 0)], code=code)
                self.assertEqual(status, 0)
                self.assertEqual(self.read(home, "runs"), "")

    @unittest.skipUnless(sys.platform.startswith("linux"), "run.sh is the Linux launcher")
    def test_a_missing_pairing_code_file_says_it_is_missing_and_ends_the_launcher(self):
        home, status = self.run_loop([(1, 0)], code=None)
        self.assertEqual(status, 2)
        self.assertEqual(self.read(home, "runs"), "1 0\n")
        err = self.read(home, "server.err")
        self.assertIn("pairing-code is missing", err)
        self.assertNotIn("is empty", err)

    @unittest.skipUnless(sys.platform.startswith("linux"), "run.sh is the Linux launcher")
    def test_setup_makes_a_new_code_when_the_file_holds_no_usable_code(self):
        text = self.script("setup.sh")
        start = text.index('code_file="$home_dir/pairing-code"')
        snippet = text[start:text.index('chmod 600 "$code_file"', start)]
        cases = {"missing": None, "empty": "", "blank": " \r\n", "mark only": "\ufeff\n",
                 "non-ASCII": "\u05e9\u05dc\u05d5\u05dd\n"}
        for name, code in cases.items():
            with self.subTest(case=name):
                home = tempfile.mkdtemp()
                self.addCleanup(shutil.rmtree, home, True)
                if code is not None:
                    with open(os.path.join(home, "pairing-code"), "w", encoding="utf-8", newline="") as f:
                        f.write(code)
                subprocess.run(["bash", "-c", "set -euo pipefail\n" + snippet],
                               env=dict(os.environ, home_dir=home, token_python="python3"), check=True)
                self.assertRegex(self.read(home, "pairing-code"), r"^[A-Za-z0-9_-]{16}\n$")
        home = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, home, True)
        with open(os.path.join(home, "pairing-code"), "w", encoding="utf-8", newline="") as f:
            f.write("\ufeffkeep-me\r\n")
        subprocess.run(["bash", "-c", "set -euo pipefail\n" + snippet],
                       env=dict(os.environ, home_dir=home, token_python="python3"), check=True)
        self.assertEqual(self.read(home, "pairing-code"), "\ufeffkeep-me\r\n")

    @unittest.skipUnless(sys.platform.startswith("linux"), "run.sh is the Linux launcher")
    def test_a_restart_loop_rolls_server_err_over_in_place(self):
        home, _ = self.run_loop([(1, 3), (1, 3), (1, 0)], err_bytes=5_000_001)
        self.assertEqual(os.path.getsize(os.path.join(home, "server.err.1")), 5_000_001)
        err = self.read(home, "server.err")
        self.assertLess(len(err), 1000)
        self.assertEqual(err.count("starting it again"), 2)

    @unittest.skipUnless(sys.platform.startswith("linux"), "run.sh is the Linux launcher")
    def test_server_err_is_kept_when_it_cannot_be_copied(self):
        home, status = self.run_loop([(1, 3), (1, 0)], err_bytes=5_000_001,
                                     more_stubs={"cp": "#!/bin/sh\nexit 1\n"})
        self.assertEqual(status, 0)
        self.assertGreater(os.path.getsize(os.path.join(home, "server.err")), 5_000_001)
        self.assertIn("starting it again", self.read(home, "server.err"))

    @unittest.skipUnless(sys.platform.startswith("linux"), "setup.sh is the Linux setup")
    def test_a_failed_start_shows_the_end_of_both_log_files(self):
        home = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, home, True)
        function = re.search(r"^show_log_tails\(\) \{.*?^\}", self.script("setup.sh"), re.M | re.S).group(0)

        def shown():
            return subprocess.run(["bash", "-c", function + '\nshow_log_tails "$1"', "bash", home], check=True,
                                  capture_output=True, text=True).stderr

        with open(os.path.join(home, "server.log"), "w") as f:
            f.write("a logged line\n")
        open(os.path.join(home, "server.err"), "w").close()
        self.assertIn("a logged line", shown())
        self.assertNotIn("server.err", shown())
        with open(os.path.join(home, "server.err"), "w") as f:
            f.write("ModuleNotFoundError: numpy\n")
        self.assertIn("a logged line", shown())
        self.assertIn("ModuleNotFoundError: numpy", shown())

    def test_the_windows_setup_shows_server_err_after_a_failed_start(self):
        shown = self.script("setup-windows.ps1").split("The last lines of its log:")[1].split("exit 1")[0]
        self.assertIn("server.err", shown)
        self.assertRegex(shown, r"Get-Content \$serverErr -Tail 15")


class Logging(unittest.TestCase):
    def test_the_log_keeps_the_servers_lines_but_not_one_per_model_pass(self):
        root, library = logging.getLogger(), logging.getLogger("faster_whisper")
        levels = root.level, library.level
        try:
            with mock.patch.object(S.logging, "basicConfig", side_effect=lambda **kw: root.setLevel(kw["level"])):
                S.setup_logging()
            self.assertTrue(S.log.isEnabledFor(logging.INFO))
            self.assertFalse(library.isEnabledFor(logging.INFO))
            self.assertTrue(library.isEnabledFor(logging.WARNING))
        finally:
            root.setLevel(levels[0])
            library.setLevel(levels[1])


class Reports(unittest.TestCase):
    def test_the_report_just_saved_survives_a_clock_change_backwards(self):
        stamps = [f"20261004-0159{i:02d}" for i in range(50)] + ["20261004-010000"]
        with tempfile.TemporaryDirectory() as folder:
            with mock.patch.object(S, "REPORTS_DIR", folder), mock.patch.object(S.time, "strftime", side_effect=stamps):
                earlier = [S.save_report(f"report {i}", "Ozen") for i in range(50)]
                name = S.save_report("after the clock changed", "Ozen")
            self.assertEqual(len(os.listdir(folder)), 50)
            self.assertIn(name, os.listdir(folder))
            self.assertIn("after the clock changed", Path(folder, name).read_text(encoding="utf-8"))
            self.assertNotIn(earlier[0], os.listdir(folder))

    def test_a_report_the_phone_sent_is_readable_only_by_the_servers_owner(self):
        import os
        import tempfile
        from unittest import mock
        previous = os.umask(0o022)
        try:
            with tempfile.TemporaryDirectory() as folder:
                reports = os.path.join(folder, "reports")
                with mock.patch.object(S, "REPORTS_DIR", reports):
                    name = S.save_report("line one\nline two", "Ozen 0.2")
                path = os.path.join(reports, name)
                self.assertEqual(os.stat(reports).st_mode & 0o777, 0o700)
                self.assertEqual(os.stat(path).st_mode & 0o777, 0o600)
                with open(path, encoding="utf-8") as f:
                    self.assertIn("line two", f.read())
        finally:
            os.umask(previous)

    def test_a_report_over_a_million_characters_is_kept_cut_to_the_first_million(self):
        with tempfile.TemporaryDirectory() as folder:
            reports = os.path.join(folder, "reports")
            with mock.patch.object(S, "REPORTS_DIR", reports):
                name = S.save_report("x" * 1_000_005, "Ozen 0.2")
            with open(os.path.join(reports, name), encoding="utf-8") as f:
                body = f.read().split("\n\n", 1)[1]
        self.assertEqual(len(body), 1_000_000)

    def test_reports_are_kept_in_the_reports_folder_next_to_the_server_as_its_readme_says(self):
        here = os.path.dirname(os.path.abspath(S.__file__))
        self.assertEqual(S.REPORTS_DIR, os.path.join(here, "reports"))
        with open(os.path.join(here, "README.md"), encoding="utf-8") as f:
            self.assertIn("`reports/`", f.read())

    def test_a_report_is_named_by_the_date_and_time_and_says_which_app_sent_it(self):
        with tempfile.TemporaryDirectory() as folder, mock.patch.object(S, "REPORTS_DIR", os.path.join(folder, "reports")):
            self.assertRegex(S.save_report("line one", "Ozen 0.2"), r"^20\d{6}-\d{6}\.txt$")
            with open(os.path.join(folder, "reports", S.save_report("line two", "")), encoding="utf-8") as f:
                self.assertEqual(f.read(), "from: unknown app\n\nline two")

    def test_a_reports_folder_an_older_server_left_open_is_closed(self):
        import os
        import tempfile
        from unittest import mock
        with tempfile.TemporaryDirectory() as folder:
            reports = os.path.join(folder, "reports")
            os.makedirs(reports)
            os.chmod(reports, 0o755)
            with mock.patch.object(S, "REPORTS_DIR", reports):
                S.save_report("line one", "Ozen 0.2")
            self.assertEqual(os.stat(reports).st_mode & 0o777, 0o700)

    def test_a_report_is_kept_even_where_permissions_cannot_be_changed(self):
        import os
        import tempfile
        from unittest import mock
        with tempfile.TemporaryDirectory() as folder:
            reports = os.path.join(folder, "reports")
            with mock.patch.object(S, "REPORTS_DIR", reports), mock.patch("os.chmod", side_effect=PermissionError("locked")):
                name = S.save_report("line one", "Ozen 0.2")
            with open(os.path.join(reports, name), encoding="utf-8") as f:
                self.assertIn("line one", f.read())

    def test_reports_sent_in_the_same_second_are_all_kept_and_the_oldest_go_first(self):
        import os
        import tempfile
        from unittest import mock
        stamps = ["20261004-090000"] * 12 + [f"20261004-0901{i:02d}" for i in range(40)]
        with tempfile.TemporaryDirectory() as folder:
            reports = os.path.join(folder, "reports")
            with mock.patch.object(S, "REPORTS_DIR", reports), mock.patch.object(S.time, "strftime", side_effect=stamps):
                names = [S.save_report(f"report {i}", "Ozen 0.2") for i in range(len(stamps))]
            self.assertEqual(len(set(names)), len(stamps))
            self.assertEqual(names[:3], ["20261004-090000.txt", "20261004-090000-2.txt", "20261004-090000-3.txt"])
            self.assertEqual(sorted(os.listdir(reports)), sorted(names[2:]))
            with open(os.path.join(reports, names[11]), encoding="utf-8") as f:
                self.assertIn("report 11", f.read())


class NamesGPU(SlowGPU):
    """Stands in for the Transcriber a connection is handed: remembers the
    names each pass was primed with."""
    name = "stand-in"
    beam = 5

    def __init__(self, fails=False):
        super().__init__(live_seconds=0.05)
        self.fails = fails
        self.hotwords = []

    @staticmethod
    def count_tokens(text):
        return len(text.split())

    async def transcribe(self, audio, language, prompt, final, hotwords=None, gate=True, beam=None):
        if self.fails:
            raise RuntimeError("CUDA error: an illegal memory access was encountered")
        self.hotwords.append(hotwords)
        return await super().transcribe(audio, language, prompt, final, hotwords, gate, beam)


class PhoneSocket:
    """A paired phone: the hello, then each message in turn; a number is a
    pause of that many seconds before the next one."""
    remote_address = ("192.168.1.20", 50000)

    def __init__(self, hello, messages):
        self.hello = json.dumps(hello)
        self.messages = messages
        self.sent = []
        self.closed = None

    async def recv(self):
        return self.hello

    async def send(self, text):
        self.sent.append(text)

    async def close(self, code=1000, reason=""):
        self.closed = (code, reason)

    async def _messages(self):
        for message in self.messages:
            if isinstance(message, float):
                await asyncio.sleep(message)
            else:
                yield message

    def __aiter__(self):
        return self._messages()


def speech_frames(seconds):
    chunk = pcm(seconds, 0.3)
    step = int(0.1 * S.RATE) * 2
    return [chunk[i:i + step] for i in range(0, len(chunk), step)]


class PhoneContract(unittest.TestCase):
    """What the phone sends and reads, taken from HomeServer.swift, against
    what this server reads and sends in a real session."""

    def phone_reads(self):
        swift = swift_source("OzenKit", "HomeServer.swift")
        parser = swift[swift.index("public init?(json: String)"):]
        parser = parser[:parser.index("default:")]
        parts = re.split(r'case "(\w+)":', parser)[1:]
        frames = {name: set(re.findall(r'object\["(\w+)"\]', body)) for name, body in zip(parts[::2], parts[1::2])}
        segment = set(re.findall(r'segment\["(\w+)"\]', parser)) | set(re.findall(r'number\("(\w+)"', parser))
        return frames, segment

    def test_every_frame_the_server_sends_carries_what_the_phone_reads(self):
        class Words(NamesGPU):
            async def transcribe(self, audio, language, prompt, final, hotwords=None, gate=True, beam=None):
                await asyncio.sleep(0.01)
                return "shalom", 0.9, [{"text": "shalom", "no_speech": 0.01, "logprob": -0.2, "compression": 1.1}]

        frames, segment_keys = self.phone_reads()
        frames["text"].update(("start_s", "end_s"))
        hello = {"type": "hello", "token": "example-code-123"}
        session = PhoneSocket(hello, [*speech_frames(1.5), json.dumps({"type": "report", "text": "the diagnostics"}),
                                      json.dumps({"type": "end"})])
        wrong = HelloSocket(json.dumps({"type": "hello", "token": "wrong-code-000"}))
        garbled = HelloSocket("not json")
        with tempfile.TemporaryDirectory() as folder, mock.patch.object(S, "REPORTS_DIR", folder), \
                self.assertLogs(S.log, "INFO"):
            asyncio.run(asyncio.wait_for(S.handle(session, Words(), "example-code-123", 1.0), 5))
            asyncio.run(S.handle(wrong, Words(), "example-code-123", 1.0))
            asyncio.run(S.handle(garbled, Words(), "example-code-123", 1.0))
        sent = [json.loads(text) for ws in (session, wrong, garbled) for text in ws.sent]
        backlog = Backlog().after_a_live_line(125)
        at = next(i for i, frame in enumerate(backlog) if frame["type"] == "skipped")
        interrupted = backlog[at + 1]
        sent.extend((backlog[at], interrupted))
        self.assertEqual({frame["type"] for frame in sent}, set(frames))
        for frame in sent:
            required = frames[frame["type"]]
            if frame["type"] == "text":
                self.assertIs(frame.get("cut_off", False), frame is interrupted)
                if frame is not interrupted:
                    required = required - {"cut_off"}
            self.assertLessEqual(required, set(frame), frame)
            for piece in frame.get("segments") or []:
                self.assertLessEqual(segment_keys, set(piece), piece)
        refused = [frame["code"] for frame in sent if frame["type"] == "error"]
        engine = swift_source("OzenKit", "HomeServerEngine.swift")
        self.assertEqual(refused, [re.search(r'code == "(\w+)"', engine).group(1), "bad_request"])

    def test_every_hello_field_the_server_reads_is_one_the_phone_sends_and_is_used(self):
        swift = swift_source("OzenKit", "HomeServer.swift")
        hello_fields = swift[swift.index("public static func hello("):swift.index("public static func vocabularyUpdate")]
        sent_keys = set(re.findall(r'"(\w+)": ', hello_fields)) | set(re.findall(r'fields\["(\w+)"\]', hello_fields))
        self.assertLessEqual({"type", "token", "language", "vocabulary", "purpose", "client", "beam"}, sent_keys)
        made = []

        class Recorded(S.Session):
            def __init__(self, *args, **kwargs):
                super().__init__(*args, **kwargs)
                made.append(self)

        hello = {"type": "hello", "version": 1, "token": "example-code-123", "language": "en", "vocabulary": ["Noa"],
                 "purpose": "captions", "client": "Ozen test build", "beam": 3}
        ws = PhoneSocket(hello, [json.dumps({"type": "end"})])
        with mock.patch.object(S, "Session", Recorded), self.assertLogs(S.log, "INFO") as logged:
            asyncio.run(asyncio.wait_for(S.handle(ws, NamesGPU(), "example-code-123", 1.0), 5))
        self.assertEqual((made[0].language, made[0].vocabulary, made[0].beam), ("en", ["Noa"], 3))
        self.assertTrue(any("captions, Ozen test build, beam 3" in line for line in logged.output), logged.output)


class LanguageCheck(unittest.TestCase):
    def hello_with(self, **fields):
        hello = {"type": "hello", "token": "example-code-123", **fields}
        ws = PhoneSocket(hello, [json.dumps({"type": "end"})])
        made = []

        class Recorded(S.Session):
            def __init__(self, *args, **kwargs):
                super().__init__(*args, **kwargs)
                made.append(self)

        with mock.patch.object(S, "Session", Recorded), self.assertLogs(S.log, "INFO"):
            asyncio.run(asyncio.wait_for(S.handle(ws, NamesGPU(), "example-code-123", 1.0), 5))
        return [json.loads(text) for text in ws.sent], made

    def test_a_language_whisper_does_not_know_is_refused_before_a_session_starts(self):
        for language in ("xx", "", 5, None, ["he"], "he.IL"):
            sent, made = self.hello_with(language=language)
            self.assertEqual([frame["type"] for frame in sent], ["error"], language)
            self.assertEqual(sent[0]["code"], "unsupported_language", language)
            self.assertEqual(made, [], language)

    def test_a_region_code_or_the_old_hebrew_code_is_read_as_the_language_it_names(self):
        for language, wanted in (("he-IL", "he"), ("iw", "he"), ("en_US", "en"), ("EN", "en")):
            sent, made = self.hello_with(language=language)
            self.assertEqual(sent[0]["type"], "ready", language)
            self.assertEqual(made[0].language, wanted)

    def test_a_hello_without_a_language_is_still_hebrew(self):
        sent, made = self.hello_with()
        self.assertEqual((sent[0]["type"], made[0].language), ("ready", "he"))

    def test_every_language_code_faster_whisper_accepts_is_accepted(self):
        expected = set(
            "af am ar as az ba be bg bn bo br bs ca cs cy da de el en es et eu fa fi fo fr gl gu ha haw he hi hr ht hu hy "
            "id is it ja jw ka kk km kn ko la lb ln lo lt lv mg mi mk ml mn mr ms mt my ne nl nn no oc pa pl ps pt ro ru "
            "sa sd si sk sl sn so sq sr su sv sw ta te tg th tk tl tr tt uk ur uz vi yi yo zh yue".split())
        self.assertEqual(len(expected), 100)
        self.assertEqual(S.WHISPER_LANGUAGES, expected)
        for code in expected:
            self.assertEqual(S.whisper_language(code), code)


class ClosingSocket(PhoneSocket):
    async def send(self, text):
        raise S.websockets.ConnectionClosed()


class HandshakeLeaks(unittest.TestCase):
    """A phone that drops, or sends an odd hello, must never leave the
    models counted as in use, or the graphics card is never freed."""

    models = OnDemand.models

    def run_handle(self, ws, models):
        with self.assertLogs(S.log, "INFO"):
            asyncio.run(asyncio.wait_for(S.handle(ws, models, "example-code-123", 1.0), 5))

    def test_a_phone_that_drops_while_the_ready_frame_is_sent_leaves_no_connection(self):
        models = self.models()
        ws = ClosingSocket({"type": "hello", "token": "example-code-123"}, [])
        self.run_handle(ws, models)
        self.assertEqual(models.connections, 0)

    def test_a_hello_with_no_word_list_still_gets_a_ready_frame_and_no_leak(self):
        models = self.models()
        ws = PhoneSocket({"type": "hello", "token": "example-code-123", "vocabulary": None},
                         [json.dumps({"type": "end"})])
        self.run_handle(ws, models)
        self.assertEqual(json.loads(ws.sent[0])["type"], "ready")
        self.assertEqual(models.connections, 0)

    def test_a_word_list_update_with_no_terms_is_empty_not_a_crash(self):
        models = self.models()
        ws = PhoneSocket({"type": "hello", "token": "example-code-123"},
                         [json.dumps({"type": "vocabulary", "terms": None}), json.dumps({"type": "end"})])
        self.run_handle(ws, models)
        self.assertEqual(models.connections, 0)

    def test_a_load_nobody_claims_is_still_unloaded_when_idle(self):
        release = threading.Event()
        clock = [1000.0]

        def slow():
            release.wait(5)
            return LoadedGPU()

        models = S.OnDemandTranscriber(slow, "turbo", 5, 600, clock=lambda: clock[0])
        ws = PhoneSocket({"type": "hello", "token": "example-code-123", "purpose": "captions"},
                         [json.dumps({"type": "end"})])

        async def scenario():
            await S.handle(ws, models, "example-code-123", 1.0)
            release.set()
            for _ in range(200):
                if models._loading is None or models._loading.done():
                    break
                await asyncio.sleep(0.01)
            await asyncio.sleep(0.05)
            clock[0] += 601
            return models.unload_if_idle(), models._loading, models._loaded

        with self.assertLogs(S.log, "INFO"):
            unloaded, loading, loaded = asyncio.run(asyncio.wait_for(scenario(), 10))
        self.assertTrue(unloaded)
        self.assertIsNone(loading)
        self.assertIsNone(loaded)

    def test_a_word_list_update_with_no_terms_clears_the_words(self):
        made = []

        class Recorded(S.Session):
            def __init__(self, *args, **kwargs):
                super().__init__(*args, **kwargs)
                made.append(self)

        ws = PhoneSocket({"type": "hello", "token": "example-code-123", "vocabulary": ["Noa"]},
                         [json.dumps({"type": "vocabulary", "terms": None}), json.dumps({"type": "end"})])
        with mock.patch.object(S, "Session", Recorded):
            self.run_handle(ws, self.models())
        self.assertEqual(made[0].vocabulary, [])

    def test_models_that_fail_to_load_leave_no_connection(self):
        def broken():
            raise RuntimeError("card full")

        models = self.models(load=broken)
        ws = PhoneSocket({"type": "hello", "token": "example-code-123"},
                         [*speech_frames(1.5), json.dumps({"type": "end"})])
        self.run_handle(ws, models)
        self.assertEqual(models.connections, 0)

    def test_models_that_fail_to_load_say_so_before_the_connection_closes(self):
        def broken():
            raise RuntimeError("card full")

        ws = PhoneSocket({"type": "hello", "token": "example-code-123"},
                         [*speech_frames(1.5), 0.6])
        self.run_handle(ws, self.models(load=broken))
        errors = [json.loads(text) for text in ws.sent if json.loads(text)["type"] == "error"]
        self.assertEqual([e["code"] for e in errors], ["models_unavailable"])
        self.assertEqual(ws.closed, (1011, "transcription failed"))


class SlowFirstLoad(unittest.TestCase):
    """A first start or first download can take longer than the 35 s of
    speech a phone waits for any answer before it gives up on the computer:
    while the models load, a captions session hears "ready" again now and
    then, a frame both phones read as a sign of life and otherwise ignore."""

    def run_loading(self, purpose, messages, load_seconds=0.45):
        release = threading.Event()

        def slow():
            release.wait(load_seconds)
            return LoadedGPU()

        models = S.OnDemandTranscriber(slow, "turbo", 5, 600)
        ws = PhoneSocket({"type": "hello", "token": "example-code-123", "purpose": purpose}, messages)
        with tempfile.TemporaryDirectory() as folder, mock.patch.object(S, "REPORTS_DIR", folder), \
                mock.patch.object(S, "STILL_LOADING_EVERY", 0.1), self.assertLogs(S.log, "INFO"):
            asyncio.run(asyncio.wait_for(S.handle(ws, models, "example-code-123", 1.0), 5))
        return [json.loads(text)["type"] for text in ws.sent]

    def test_a_captions_session_hears_ready_again_while_the_models_load_and_not_after(self):
        types_sent = self.run_loading("captions", [*speech_frames(1.5), 1.0, json.dumps({"type": "end"})])
        first_text = types_sent.index("text")
        self.assertGreaterEqual(types_sent[:first_text].count("ready"), 3, types_sent)
        self.assertNotIn("ready", types_sent[first_text:], types_sent)

    def test_a_load_longer_than_the_computer_can_hold_speech_for_stops_saying_ready(self):
        # The computer holds 120 s of speech and drops the oldest after that,
        # so a phone must be left to give up before then.
        with mock.patch.object(S, "PHONE_GIVES_UP_AFTER", S.Session.max_backlog - 0.35):
            types_sent = self.run_loading("captions", [1.5, json.dumps({"type": "end"})], load_seconds=1.2)
        self.assertIn(types_sent.count("ready"), range(2, 6), types_sent)

    def test_a_report_still_gets_report_saved_as_its_first_answer_after_ready(self):
        types_sent = self.run_loading("report", [0.3, json.dumps({"type": "report", "text": "the diagnostics"}),
                                                 0.3, json.dumps({"type": "end"})])
        self.assertEqual(types_sent[:2], ["ready", "report_saved"], types_sent)
        self.assertEqual(types_sent.count("ready"), 1, types_sent)

    def test_models_already_in_memory_send_ready_once(self):
        models = S.OnDemandTranscriber(LoadedGPU, "turbo", 5, 600)
        models._loaded = LoadedGPU()
        ws = PhoneSocket({"type": "hello", "token": "example-code-123"}, [*speech_frames(1.5), 0.5,
                                                                          json.dumps({"type": "end"})])
        with mock.patch.object(S, "STILL_LOADING_EVERY", 0.1), self.assertLogs(S.log, "INFO"):
            asyncio.run(asyncio.wait_for(S.handle(ws, models, "example-code-123", 1.0), 5))
        self.assertEqual([json.loads(text)["type"] for text in ws.sent].count("ready"), 1)


class OtherLanguages(unittest.TestCase):
    """The Hebrew models stay for Hebrew; a phone whose people speak another
    language is captioned by the general model, loaded only when such a
    phone connects."""

    def ready_model(self, language, general):
        hello = {"type": "hello", "token": "example-code-123", "purpose": "check"}
        if language is not None:
            hello["language"] = language
        ws = PhoneSocket(hello, [json.dumps({"type": "end"})])
        with self.assertLogs(S.log, "INFO"):
            asyncio.run(asyncio.wait_for(S.handle(ws, NamesGPU(), "example-code-123", 1.0, general=general), 5))
        return json.loads(ws.sent[0])["model"]

    def test_a_phone_for_another_language_gets_the_general_model_and_a_hebrew_one_the_hebrew_models(self):
        loads = []

        def load():
            loads.append(1)
            return LoadedGPU()

        general = S.OnDemandTranscriber(load, "large-v3-turbo", 5, 600)
        self.assertEqual(self.ready_model("he", general), "stand-in")
        self.assertEqual(self.ready_model(None, general), "stand-in")
        self.assertEqual(loads, [])
        self.assertEqual(self.ready_model("en", general), "large-v3-turbo")
        self.assertEqual(self.ready_model("ru", general), "large-v3-turbo")
        self.assertEqual(general.connections, 0)

    def test_without_a_general_model_every_language_gets_the_one_model_as_before(self):
        self.assertEqual(self.ready_model("en", None), "stand-in")

    def test_a_whole_english_session_runs_through_the_general_model_told_its_language(self):
        languages = []

        class Heard(LoadedGPU):
            async def transcribe(self, audio, language, prompt, final, hotwords=None, gate=True, beam=None):
                languages.append(language)
                return await super().transcribe(audio, language, prompt, final, hotwords, gate, beam)

        general = S.OnDemandTranscriber(Heard, "large-v3-turbo", 5, 600)
        hebrew = NamesGPU()
        ws = PhoneSocket({"type": "hello", "token": "example-code-123", "language": "en"},
                         [*speech_frames(1.5), json.dumps({"type": "end"})])
        with self.assertLogs(S.log, "INFO"):
            asyncio.run(asyncio.wait_for(S.handle(ws, hebrew, "example-code-123", 1.0, general=general), 5))
        self.assertEqual(set(languages), {"en"})
        self.assertEqual(hebrew.passes, [])
        self.assertIn("shalom", " ".join(ws.sent))


class SessionAfterHello(unittest.TestCase):
    def test_session_labels_stay_on_one_line(self):
        hello = {"type": "hello", "token": "example-code-123", "client": "Test\nPhone", "purpose": "Test\rRun"}
        ws = PhoneSocket(hello, [json.dumps({"type": "end"})])
        with self.assertLogs(S.log, "INFO") as logged:
            asyncio.run(asyncio.wait_for(S.handle(ws, NamesGPU(), "example-code-123", 1.0), 5))
        self.assertIn("Test Run, Test Phone", logged.output[0])
        self.assertEqual(len(logged.output[0].splitlines()), 1)

    def test_sound_waits_for_space_during_a_pass(self):
        async def check():
            started, release = asyncio.Event(), asyncio.Event()
            class Held(NamesGPU):
                async def transcribe(self, *args, **kwargs):
                    started.set()
                    await release.wait()
                    return await super().transcribe(*args, **kwargs)

            class Phone(PhoneSocket):
                async def _messages(self):
                    yield pcm(2, 0.3)
                    await started.wait()
                    for _ in range(10):
                        yield pcm(60, 0)
                    yield json.dumps({"type": "end"})

            phone = Phone({"type": "hello", "token": "example-code-123"}, [])
            sizes = []
            add = S.Session.add_chunk
            def record(session, chunk):
                add(session, chunk)
                sizes.append(len(session.buf))
                if sizes[-1] >= 120 * S.RATE:
                    asyncio.get_running_loop().call_soon(release.set)

            with mock.patch.object(S.Session, "add_chunk", record):
                await S.handle(phone, Held(), "example-code-123", 1.0)
            self.assertEqual(max(sizes), 120 * S.RATE)
            self.assertTrue(release.is_set())
            self.assertEqual(json.loads(phone.sent[0])["type"], "ready")
        asyncio.run(asyncio.wait_for(check(), 20))

    def test_new_names_reach_the_next_pass_a_report_is_kept_junk_is_skipped_and_end_finishes_the_line(self):
        import os
        import tempfile
        from unittest import mock
        hello = {"type": "hello", "token": "example-code-123", "vocabulary": ["Ruti"], "client": "Ozen test"}
        messages = ["not json", "[1, 2]", json.dumps({"type": "vocabulary", "terms": ["Dana", "Yossi"]}),
                    *speech_frames(1.5),
                    json.dumps({"type": "report", "text": "the diagnostics"}),
                    json.dumps({"type": "end"})]
        ws, gpu = PhoneSocket(hello, messages), NamesGPU()
        with tempfile.TemporaryDirectory() as folder:
            reports = os.path.join(folder, "reports")
            with mock.patch.object(S, "REPORTS_DIR", reports), self.assertLogs(S.log, "INFO") as logged:
                asyncio.run(asyncio.wait_for(S.handle(ws, gpu, "example-code-123", 1.0), 5))
            frames = [json.loads(text) for text in ws.sent]
            self.assertEqual(frames[0]["type"], "ready")
            saved = [f["name"] for f in frames if f["type"] == "report_saved"]
            self.assertEqual(len(saved), 1, frames)
            with open(os.path.join(reports, saved[0]), encoding="utf-8") as f:
                report = f.read()
        self.assertIn("from: Ozen test", report)
        self.assertIn("the diagnostics", report)
        finals = [f for f in frames if f["type"] == "text" and f["final"]]
        self.assertEqual([f["text"] for f in finals], ["שלום"])
        self.assertEqual(gpu.hotwords[-1], "Dana, Yossi")
        self.assertNotIn("Ruti", "".join(h or "" for h in gpu.hotwords))
        self.assertIsNone(ws.closed)
        self.assertTrue(any("1 lines" in line for line in logged.output), logged.output)

    def test_a_names_list_is_kept_to_its_first_200_at_hello_and_on_an_update(self):
        made = []

        class Recorded(S.Session):
            def __init__(self, *args, **kwargs):
                super().__init__(*args, **kwargs)
                self.at_hello = list(self.vocabulary)
                made.append(self)

        first, second = [f"first{i}" for i in range(250)], [f"second{i}" for i in range(300)]
        hello = {"type": "hello", "token": "example-code-123", "vocabulary": first}
        ws = PhoneSocket(hello, [json.dumps({"type": "vocabulary", "terms": second}), json.dumps({"type": "end"})])
        with mock.patch.object(S, "Session", Recorded), self.assertLogs(S.log, "INFO"):
            asyncio.run(asyncio.wait_for(S.handle(ws, NamesGPU(), "example-code-123", 1.0), 5))
        self.assertEqual(made[0].at_hello, first[:200])
        self.assertEqual(made[0].vocabulary, second[:200])

    def test_a_long_purpose_and_app_name_are_cut_in_the_log_and_the_report(self):
        hello = {"type": "hello", "token": "example-code-123", "purpose": "p" * 30, "client": "c" * 100}
        ws = PhoneSocket(hello, [json.dumps({"type": "report", "text": "the diagnostics"}), json.dumps({"type": "end"})])
        with tempfile.TemporaryDirectory() as folder:
            reports = os.path.join(folder, "reports")
            with mock.patch.object(S, "REPORTS_DIR", reports), self.assertLogs(S.log, "INFO") as logged:
                asyncio.run(asyncio.wait_for(S.handle(ws, NamesGPU(), "example-code-123", 1.0), 5))
            saved = [json.loads(text)["name"] for text in ws.sent if json.loads(text)["type"] == "report_saved"]
            with open(os.path.join(reports, saved[0]), encoding="utf-8") as f:
                report = f.read()
        self.assertTrue(report.startswith("from: " + "c" * 80 + "\n"), report[:120])
        opened = next(line for line in logged.output if "session from" in line)
        self.assertIn("p" * 20 + ",", opened)
        self.assertNotIn("p" * 21, opened)
        self.assertNotIn("c" * 81, opened)

    def test_a_phone_that_only_checked_and_hung_up_leaves_no_worker_running(self):
        hello = {"type": "hello", "token": "example-code-123"}
        ws = PhoneSocket(hello, [])

        async def check():
            await S.handle(ws, NamesGPU(), "example-code-123", 0.3)
            await asyncio.sleep(0.1)
            return [t for t in asyncio.all_tasks() if t is not asyncio.current_task() and not t.done()]

        with self.assertLogs(S.log, "INFO"):
            left = asyncio.run(check())
        self.assertEqual(left, [])

    def test_a_pass_that_fails_closes_the_connection_so_the_phone_stops_waiting(self):
        hello = {"type": "hello", "token": "example-code-123"}
        ws = PhoneSocket(hello, [*speech_frames(1.5), 0.6])
        with self.assertLogs(S.log, "ERROR") as logged:
            asyncio.run(asyncio.wait_for(S.handle(ws, NamesGPU(fails=True), "example-code-123", 0.3), 5))
        self.assertEqual(ws.closed, (1011, "transcription failed"))
        self.assertTrue(any("CUDA error" in line for line in logged.output), logged.output)

    def test_a_pass_that_fails_says_why_before_it_closes(self):
        hello = {"type": "hello", "token": "example-code-123"}
        ws = PhoneSocket(hello, [*speech_frames(1.5), 0.6])
        with self.assertLogs(S.log, "ERROR"):
            asyncio.run(asyncio.wait_for(S.handle(ws, NamesGPU(fails=True), "example-code-123", 0.3), 5))
        errors = [json.loads(text) for text in ws.sent if json.loads(text)["type"] == "error"]
        self.assertEqual([e["code"] for e in errors], ["transcription_failed"])
        self.assertEqual(ws.closed, (1011, "transcription failed"))

    def test_a_report_that_was_written_is_saved_even_when_an_old_one_cannot_be_removed(self):
        with tempfile.TemporaryDirectory() as folder:
            for n in range(50):
                with open(os.path.join(folder, f"20200101-0000{n:02d}.txt"), "w") as f:
                    f.write("old")
            with mock.patch.object(S, "REPORTS_DIR", folder), \
                    mock.patch.object(S.os, "remove", side_effect=PermissionError("held open")):
                name = S.save_report("the diagnostics", "app")
            self.assertTrue(os.path.exists(os.path.join(folder, name)))

    def test_a_report_the_disk_has_no_room_for_is_answered_leaves_no_empty_file_and_captions_go_on(self):
        class FullDisk:
            def __init__(self, f):
                self.f = f

            def __enter__(self):
                return self

            def __exit__(self, *exc):
                self.f.close()

            def write(self, text):
                raise OSError(errno.ENOSPC, "No space left on device")

        def full_open(*args, **kwargs):
            return FullDisk(open(*args, **kwargs))

        hello = {"type": "hello", "token": "example-code-123"}
        ws = PhoneSocket(hello, [json.dumps({"type": "report", "text": "the diagnostics"}), *speech_frames(1.5),
                                 json.dumps({"type": "end"})])
        with tempfile.TemporaryDirectory() as folder:
            reports = os.path.join(folder, "reports")
            with mock.patch.object(S, "REPORTS_DIR", reports), mock.patch.object(S, "open", full_open, create=True), \
                    self.assertLogs(S.log, "INFO") as logged:
                asyncio.run(asyncio.wait_for(S.handle(ws, NamesGPU(), "example-code-123", 1.0), 5))
            left = os.listdir(reports)
        frames = [json.loads(text) for text in ws.sent]
        self.assertEqual([f["type"] for f in frames[:2]], ["ready", "error"], frames)
        self.assertEqual(frames[1]["code"], "report_not_saved")
        self.assertNotIn("report_saved", [f["type"] for f in frames])
        self.assertEqual(left, [])
        self.assertEqual([f["text"] for f in frames if f["type"] == "text" and f["final"]], ["שלום"])
        self.assertIsNone(ws.closed)
        self.assertTrue(any("No space left" in line for line in logged.output), logged.output)


class OddNamesFromThePhone(unittest.TestCase):
    """A name cut mid-emoji or absurdly long must not end the session."""

    class Strict(NamesGPU):
        @staticmethod
        def count_tokens(text):
            return len(text.encode())

    def run_session(self, hello_names, update=None):
        hello = {"type": "hello", "token": "example-code-123", "vocabulary": hello_names}
        messages = [json.dumps({"type": "vocabulary", "terms": update})] if update is not None else []
        ws, gpu = PhoneSocket(hello, [*messages, *speech_frames(1.5), json.dumps({"type": "end"})]), self.Strict()
        with self.assertLogs(S.log, "INFO") as logged:
            asyncio.run(asyncio.wait_for(S.handle(ws, gpu, "example-code-123", 1.0), 5))
        frames = [json.loads(text) for text in ws.sent]
        self.assertEqual(frames[0]["type"], "ready")
        self.assertFalse(any(f["type"] == "error" for f in frames), frames)
        self.assertIsNone(ws.closed)
        self.assertFalse(any("ended with" in line or "failed" in line for line in logged.output), logged.output)
        self.assertEqual([f["text"] for f in frames if f["type"] == "text" and f["final"]], ["שלום"])
        return gpu

    def test_a_name_with_half_an_emoji_at_hello_does_not_end_the_session(self):
        gpu = self.run_session(["a\ud83d", "Dana"])
        self.assertEqual(gpu.hotwords[-1], "a, Dana")

    def test_a_name_with_half_an_emoji_in_an_update_does_not_end_the_session(self):
        gpu = self.run_session([], ["a\ud83d", "Dana"])
        self.assertEqual(gpu.hotwords[-1], "a, Dana")

    def test_a_huge_name_is_cut_at_hello_and_in_an_update(self):
        for gpu in (self.run_session(["x" * 100000, "Dana"]), self.run_session([], ["x" * 100000, "Dana"])):
            for hot in gpu.hotwords:
                self.assertLessEqual(max(len(t) for t in (hot or "").split(", ")), 64)

    def test_names_are_cleaned_once_where_they_arrive(self):
        self.assertEqual(S.clean_vocabulary([" Dana ", "Dana", "", "  ", "Yo\x00ssi", "a\ud83d", 7, "😀 ok", "z" * 500]),
                         ["Dana", "Yossi", "a", "7", "😀 ok", "z" * 64])
        self.assertEqual(len(S.clean_vocabulary([f"n{i}" for i in range(300)])), 200)
        self.assertEqual(S.clean_vocabulary("not a list"), [])


class BadFramesFromPairedPhone(unittest.TestCase):
    def run_session(self, messages):
        hello = {"type": "hello", "token": "example-code-123"}
        ws = PhoneSocket(hello, messages)
        with self.assertLogs(S.log, "INFO") as logged:
            asyncio.run(asyncio.wait_for(S.handle(ws, NamesGPU(), "example-code-123", 0.3), 5))
        return ws, [json.loads(t) for t in ws.sent], logged.output

    def test_an_audio_frame_cut_mid_sample_does_not_end_the_session(self):
        ws, frames, log_lines = self.run_session([b"\x01", *speech_frames(1.5), json.dumps({"type": "end"})])
        self.assertFalse(any("ended with" in line for line in log_lines), log_lines)
        self.assertEqual([f["text"] for f in frames if f["type"] == "text" and f["final"]], ["שלום"])

    def test_a_report_with_half_a_character_pair_is_still_saved(self):
        import tempfile
        from unittest import mock
        with tempfile.TemporaryDirectory() as folder:
            reports = os.path.join(folder, "reports")
            with mock.patch.object(S, "REPORTS_DIR", reports):
                ws, frames, log_lines = self.run_session([json.dumps({"type": "report", "text": "a\ud800b"}),
                                                          json.dumps({"type": "end"})])
                saved = [f["name"] for f in frames if f["type"] == "report_saved"]
                kept = {n: open(os.path.join(reports, n), encoding="utf-8").read() for n in os.listdir(reports)}
        self.assertFalse(any("ended with" in line for line in log_lines), log_lines)
        self.assertEqual(list(kept), saved)
        self.assertEqual([text.endswith("\n\na?b") for text in kept.values()], [True])


class DocNumbers(unittest.TestCase):
    """The numbers the server's README and the home computer pages promise, read
    from the code that keeps them."""

    def doc(self, *parts):
        with open(os.path.join(os.path.dirname(os.path.abspath(S.__file__)), *parts), encoding="utf-8") as f:
            return " ".join(f.read().split())

    def test_the_server_readme_gives_the_servers_own_numbers(self):
        readme = self.doc("README.md")
        self.assertEqual(S.LOAD_RETRY_SECONDS, 60)
        self.assertIn("the server tries again every minute", readme)
        self.assertEqual(S.MIN_VOICE_SECONDS, 0.2)
        self.assertIn("and less than a fifth of a second in all)", readme)
        self.assertIn(f"each copy is limited to about {S.NAMES_TOKENS} tokens", readme)
        self.assertIn(f"({S.Session.pause} s of that is the quiet the server waits for", readme)
        with mock.patch.object(S, "download_model", lambda name, local_files_only=False: name), \
                mock.patch.object(S, "WhisperModel", lambda path, device, compute_type: BrokenGPU()):
            limit = S.Transcriber("live", "cuda", "int8_float16", 5, 0).failures_before_exit
        self.assertEqual(limit, 3)
        self.assertIn("also when three passes in a row fail", readme)

    def test_the_phone_and_the_server_give_the_protocol_version_both_document(self):
        swift = swift_source("OzenKit", "HomeServer.swift")
        version = int(re.search(r"static let protocolVersion = (\d+)", swift).group(1))
        self.assertEqual(version, S.PROTOCOL_VERSION)
        self.assertIn(f"/// Protocol version {version}.", swift)
        docstring = " ".join(S.__doc__.split())
        self.assertIn(f"Protocol, version {version}.", docstring)
        self.assertIn(f'{{"type": "hello", "version": {version},', docstring)
        self.assertIn(f'{{"type": "ready", "model": "...", "version": {version}}}', docstring)

    def test_the_home_computer_requirements_give_the_pause_that_finishes_a_line(self):
        self.assertIn(f"a sentence counts as finished after a {S.Session.pause} s pause whatever the card",
                      self.doc("..", "docs", "home-computer-requirements.md"))

    def test_the_linux_removal_steps_undo_each_step_the_linux_setup_took(self):
        removal = self.doc("..", "docs", "home-computer.md").split("## Removing it", 1)[1]
        readme = self.doc("README.md")
        folder = re.search(r'home_dir="\$\{OZEN_HOME:-\$HOME/([^}]+)\}"', self.doc("setup.sh")).group(1)
        here = os.path.dirname(os.path.abspath(S.__file__))
        self.assertEqual(os.path.dirname(S.REPORTS_DIR), here)
        with open(S.__file__, encoding="utf-8") as f:
            self.assertIn('"--cert-dir", default=os.path.dirname(os.path.abspath(__file__))', f.read())
        self.assertIn(f"rm -r ~/{folder}", removal)
        path, name = re.search(r"Save this as `(~/\.config/systemd/user/([\w-]+)\.service)`", readme).groups()
        self.assertIn(f"systemctl --user enable --now {name}", readme)
        self.assertIn(f"systemctl --user disable --now {name}", removal)
        self.assertIn(f"rm {path}", removal)
        self.assertIn('sudo loginctl enable-linger "$USER"', readme)
        self.assertIn('sudo loginctl disable-linger "$USER"', removal)
        rules = re.findall(r"`sudo ufw allow (from \S+ to any port \d+ proto tcp)`", readme)
        self.assertTrue(rules, "No example firewall rule in the setup instructions")
        for rule in rules:
            self.assertIn(f"sudo ufw delete allow {rule}", removal)


class EncryptedHomePort(unittest.TestCase):
    def test_a_real_tls_handshake_shows_the_certificate_whose_pin_the_pairing_link_carries(self):
        import lan_tls
        import ssl
        import tempfile

        async def handshake(context, folder):
            async def hello(reader, writer):
                writer.close()

            server = await asyncio.start_server(hello, "127.0.0.1", 0, ssl=context)
            port = server.sockets[0].getsockname()[1]
            client = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
            client.check_hostname = False
            client.verify_mode = ssl.CERT_NONE
            _, writer = await asyncio.open_connection("127.0.0.1", port, ssl=client)
            der = writer.get_extra_info("ssl_object").getpeercert(binary_form=True)
            writer.close()
            server.close()
            return der

        with tempfile.TemporaryDirectory() as folder:
            context = S.tls_context(folder)
            der = asyncio.run(asyncio.wait_for(handshake(context, folder), 10))
            expected = lan_tls.certificate_pin(os.path.join(folder, "lan-cert.pem"))
        self.assertEqual(lan_tls.der_pin(der), expected)

    @unittest.skipUnless(any(os.path.isdir(os.path.join(p, "websockets", "asyncio")) for p in sys.path),
                         "needs the real websockets package")
    def test_a_phone_over_tls_gets_the_same_ready_and_error_answers_as_on_the_plain_port(self):
        import lan_tls
        import ssl
        import tempfile

        loaded = {name: module for name, module in sys.modules.items() if name.split(".")[0] == "websockets"}
        for name in loaded:
            del sys.modules[name]
        import websockets

        def restore():
            for name in [name for name in sys.modules if name.split(".")[0] == "websockets"]:
                del sys.modules[name]
            sys.modules.update(loaded)

        self.addCleanup(restore)
        self.enterContext(mock.patch.object(S, "websockets", websockets))

        class Models:
            name = "model"
            beam = 1

        async def ask(token):
            context = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
            context.check_hostname = False
            context.verify_mode = ssl.CERT_NONE
            async with websockets.connect(f"wss://127.0.0.1:{port}", ssl=context) as ws:
                der = ws.transport.get_extra_info("ssl_object").getpeercert(binary_form=True)
                await ws.send(json.dumps({"type": "hello", "token": token, "purpose": "check"}))
                return lan_tls.der_pin(der), json.loads(await asyncio.wait_for(ws.recv(), 5))

        async def run(folder):
            nonlocal port
            context = S.tls_context(folder)
            async with websockets.serve(lambda ws: S.handle(ws, Models(), "example-code-123", 1.0), "127.0.0.1", 0, ssl=context) as server:
                port = server.sockets[0].getsockname()[1]
                good = await ask("example-code-123")
                bad = await ask("wrong")
            return good, bad

        port = 0
        with tempfile.TemporaryDirectory() as folder:
            (pin, ready), (_, refused) = asyncio.run(asyncio.wait_for(run(folder), 20))
            self.assertEqual(pin, lan_tls.certificate_pin(os.path.join(folder, "lan-cert.pem")))
        self.assertEqual(ready["type"], "ready")
        self.assertEqual((refused["type"], refused["code"]), ("error", "unauthorized"))


class RefusedPeers(unittest.TestCase):
    @unittest.skipUnless(any(os.path.isdir(os.path.join(p, "websockets", "asyncio")) for p in sys.path),
                         "needs the real websockets package")
    def test_a_refused_peer_that_never_says_goodbye_loses_its_socket_within_seconds(self):
        import base64

        loaded = {name: module for name, module in sys.modules.items() if name.split(".")[0] == "websockets"}
        for name in loaded:
            del sys.modules[name]
        import websockets

        def restore():
            for name in [name for name in sys.modules if name.split(".")[0] == "websockets"]:
                del sys.modules[name]
            sys.modules.update(loaded)

        self.addCleanup(restore)
        self.enterContext(mock.patch.object(S, "websockets", websockets))

        def frame(text):
            payload = text.encode()
            mask = os.urandom(4)
            return bytes([0x81, 0x80 | len(payload)]) + mask + bytes(b ^ mask[i % 4] for i, b in enumerate(payload))

        async def rude(port, hello):
            reader, writer = await asyncio.open_connection("127.0.0.1", port)
            key = base64.b64encode(os.urandom(16)).decode()
            writer.write(f"GET / HTTP/1.1\r\nHost: x\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
                         f"Sec-WebSocket-Key: {key}\r\nSec-WebSocket-Version: 13\r\n\r\n".encode() + frame(hello))
            await writer.drain()
            await reader.readuntil(b"\r\n\r\n")
            started = time.monotonic()
            await asyncio.wait_for(reader.read(-1), 15)
            writer.close()
            return time.monotonic() - started

        async def run():
            async with websockets.serve(lambda ws: S.handle(ws, None, "example-code-123", 1.0), "127.0.0.1", 0) as server:
                port = server.sockets[0].getsockname()[1]
                return await asyncio.gather(
                    rude(port, json.dumps({"type": "hello", "token": "wrong-code-789"})),
                    rude(port, "not a hello"))

        with self.assertLogs(S.log, "WARNING"):
            held = asyncio.run(asyncio.wait_for(run(), 30))
        for seconds in held:
            self.assertLess(seconds, S.REFUSED_GOODBYE_WAIT + 2)


class EncryptedLinkCannotOpen(unittest.TestCase):
    def listen(self, folder, context=None, serve=None):
        args = types.SimpleNamespace(tls_port=8766, host="127.0.0.1", cert_dir=folder)
        context = context or mock.Mock(return_value=None)
        serve = serve or mock.MagicMock()

        async def run():
            async with contextlib.AsyncExitStack() as servers:
                await S.listen_encrypted(args, None, servers)

        with mock.patch.object(S, "tls_context", context), \
                mock.patch.object(S.websockets, "serve", serve, create=True):
            asyncio.run(run())

    def test_a_port_already_in_use_is_logged_as_an_error_and_shown_on_the_pairing_page(self):
        with tempfile.TemporaryDirectory() as folder:
            page = os.path.join(folder, "pairing.html")
            with open(page, "w", encoding="utf-8") as f:
                f.write("<h1>Ozen: pair a phone with this computer</h1>\n<p>code</p>")
            busy = mock.Mock(side_effect=OSError(errno.EADDRINUSE, "Address already in use"))
            with self.assertLogs(S.log, "ERROR") as logged:
                self.listen(folder, serve=busy)
            self.assertIn("another program is already using port 8766", logged.output[0])
            with open(page, encoding="utf-8") as f:
                self.assertIn("another program is already using port 8766", f.read())

    def test_a_missing_library_is_logged_as_an_error_and_written_for_the_pairing_page(self):
        with tempfile.TemporaryDirectory() as folder:
            missing = mock.Mock(side_effect=ImportError("No module named 'cryptography'"))
            with self.assertLogs(S.log, "ERROR") as logged:
                self.listen(folder, context=missing)
            self.assertIn("'cryptography' library is missing", logged.output[0])
            with open(os.path.join(folder, "encrypted-link-problem.txt"), encoding="utf-8") as f:
                self.assertIn("Phones paired to it can't connect", f.read())

    def test_certificate_files_that_cannot_be_read_leave_the_plain_port_working(self):
        with tempfile.TemporaryDirectory() as folder:
            damaged = mock.Mock(side_effect=ValueError("Unable to load PEM file"))
            with self.assertLogs(S.log, "ERROR") as logged:
                self.listen(folder, context=damaged)
            self.assertIn("The plain port still works", logged.output[0])
            with open(os.path.join(folder, "encrypted-link-problem.txt"), encoding="utf-8") as f:
                self.assertIn("Unable to load PEM file", f.read())

    def test_an_encrypted_link_that_opens_clears_an_old_problem(self):
        with tempfile.TemporaryDirectory() as folder:
            problem = os.path.join(folder, "encrypted-link-problem.txt")
            with open(problem, "w", encoding="utf-8") as f:
                f.write("old problem")
            serve = mock.MagicMock()
            serve.return_value.__aenter__ = mock.AsyncMock()
            serve.return_value.__aexit__ = mock.AsyncMock(return_value=False)
            self.listen(folder, serve=serve)
            self.assertFalse(os.path.exists(problem))


class PlainProblems(unittest.TestCase):
    def page(self, folder):
        path = os.path.join(folder, "pairing.html")
        with open(path, "w", encoding="utf-8") as f:
            f.write("<h1>Ozen: pair a phone with this computer</h1>\n<p>code</p>")
        return path

    def read(self, path):
        with open(path, encoding="utf-8") as f:
            return f.read()

    def test_a_wrong_pairing_code_is_logged_by_name_and_never_repeated(self):
        guess = "guessed-code-123"
        ws = HelloSocket(S.json.dumps({"type": "hello", "token": guess}))
        with self.assertLogs(S.log, "WARNING") as logged:
            asyncio.run(S.handle(ws, None, "real-code-456", 1.0))
        text = "\n".join(logged.output)
        self.assertIn("wrong pairing code from", text)
        self.assertNotIn(guess, text)
        self.assertNotIn("real-code-456", text)

    def test_a_port_that_is_taken_stops_the_server_with_one_plain_sentence(self):
        with tempfile.TemporaryDirectory() as folder:
            page = self.page(folder)
            taken = socket.socket()
            self.addCleanup(taken.close)
            taken.bind(("127.0.0.1", 0))
            taken.listen()
            port = taken.getsockname()[1]
            args = types.SimpleNamespace(host="127.0.0.1", port=port, tls_port=0, cert_dir=folder, live_interval=0.3)

            class Binds:
                def __init__(self, handler, host, port, **kwargs):
                    self.address = (host, port)

                async def __aenter__(self):
                    with socket.socket() as probe:
                        probe.bind(self.address)
                    return self

                async def __aexit__(self, *exc):
                    return False

            with mock.patch.object(S.websockets, "serve", Binds, create=True), \
                    self.assertLogs(S.log, "ERROR"), self.assertRaises(SystemExit) as stopped:
                asyncio.run(S.serve(args, None, "code", None))
            self.assertIn(f"Another program is already using port {port}", str(stopped.exception))
            self.assertEqual(stopped.exception.code, S.PORT_TAKEN_EXIT)
            self.assertIn(f"Another program is already using port {port}", self.read(page))

    def test_the_windows_port_taken_error_is_understood_too(self):
        error = OSError(10048, "Only one usage of each socket address")
        self.assertTrue(S.port_is_taken(error))
        self.assertFalse(S.port_is_taken(OSError(errno.EACCES, "denied")))

    def test_main_waits_before_a_port_taken_exit_so_the_restart_is_not_instant(self):
        with tempfile.TemporaryDirectory() as folder:
            async def busy(*args, **kwargs):
                raise S.port_taken_exit(8765, folder)

            with mock.patch.object(S, "serve", busy), mock.patch.object(S, "Transcriber", lambda *a: types.SimpleNamespace(
                    transcribe=mock.AsyncMock(return_value=("", None, [])))), \
                    mock.patch.object(S.time, "sleep") as sleep, \
                    mock.patch.object(sys, "argv", ["ozen_server.py", "--cert-dir", folder]), \
                    mock.patch.dict("os.environ", {"OZEN_TOKEN": "x"}), self.assertLogs(S.log, "ERROR"):
                with self.assertRaises(SystemExit) as stopped:
                    asyncio.run(S.main())
            self.assertEqual(stopped.exception.code, S.PORT_TAKEN_EXIT)
            sleep.assert_called_once_with(S.LOAD_RETRY_SECONDS)

    def test_a_model_that_fails_to_load_is_written_for_the_pairing_page(self):
        with tempfile.TemporaryDirectory() as folder:
            page = self.page(folder)

            def broken(*args, **kwargs):
                raise RuntimeError("CUDA failed with error out of memory")

            with mock.patch.object(S, "Transcriber", broken), mock.patch.object(S.time, "sleep"), \
                    mock.patch.object(sys, "argv", ["ozen_server.py", "--cert-dir", folder]), \
                    mock.patch.dict("os.environ", {"OZEN_TOKEN": "x"}), self.assertLogs(S.log, "CRITICAL"):
                with self.assertRaises(SystemExit):
                    asyncio.run(S.main())
            sentence = self.read(os.path.join(folder, "last-problem.txt"))
            self.assertIn("speech models could not be loaded", sentence)
            self.assertIn("speech models could not be loaded", self.read(page))

    def test_models_that_fail_to_load_on_demand_are_written_for_the_pairing_page_and_cleared_when_they_load(self):
        with tempfile.TemporaryDirectory() as folder:
            page = self.page(folder)
            outcomes = [RuntimeError("card full"), object()]

            def load():
                outcome = outcomes.pop(0)
                if isinstance(outcome, Exception):
                    raise outcome
                return outcome

            models = S.OnDemandTranscriber(load, "turbo", 5, 600)
            S.watch_problems(folder)
            self.addCleanup(S.watch_problems, "")

            async def run():
                with self.assertLogs(S.log, "ERROR"):
                    with self.assertRaises(RuntimeError):
                        await models.loaded()
                self.assertIn("speech models could not be loaded", self.read(page))
                await models.loaded()

            asyncio.run(run())
            self.assertNotIn("speech models could not be loaded", self.read(page))

    def test_the_models_notice_stays_while_either_on_demand_model_fails(self):
        with tempfile.TemporaryDirectory() as folder:
            page = self.page(folder)
            primary_outcomes = [RuntimeError("card full"), object()]

            def primary_load():
                outcome = primary_outcomes.pop(0)
                if isinstance(outcome, Exception):
                    raise outcome
                return outcome

            primary = S.OnDemandTranscriber(primary_load, "turbo", 5, 600)
            general = S.OnDemandTranscriber(object, "large-v3-turbo", 5, 600)
            S.watch_problems(folder)
            self.addCleanup(S.watch_problems, "")
            notice = "speech models could not be loaded"

            async def run():
                with self.assertLogs(S.log, "ERROR"):
                    with self.assertRaises(RuntimeError):
                        await primary.loaded()
                await general.loaded()
                self.assertIn(notice, self.read(page))
                await primary.loaded()

            asyncio.run(run())
            self.assertNotIn(notice, self.read(page))

    def test_a_good_pairing_code_reveals_a_model_failure_until_loading_succeeds(self):
        with tempfile.TemporaryDirectory() as folder:
            page = self.page(folder)
            S.watch_problems(folder)
            self.addCleanup(S.watch_problems, "")
            models = S.OnDemandTranscriber(mock.Mock(side_effect=[RuntimeError("card full"), object()]), "turbo", 5, 600)

            async def run():
                with self.assertRaises(RuntimeError):
                    await models.loaded()
                for token, expected, missing in [
                    ("wrong", "wrong pairing code", "speech models could not be loaded"),
                    ("correct", "speech models could not be loaded", "wrong pairing code"),
                ]:
                    ws = PhoneSocket({"type": "hello", "token": token, "purpose": "check"}, [])
                    await S.handle(ws, models, "correct", 1.0)
                    self.assertIn(expected, self.read(page))
                    self.assertNotIn(missing, self.read(page))
                await models.loaded()
                self.assertNotIn("speech models could not be loaded", self.read(page))

            asyncio.run(run())

    def test_a_refused_phone_is_the_newest_problem_and_a_good_phone_clears_it(self):
        with tempfile.TemporaryDirectory() as folder:
            page = self.page(folder)
            S.link_status.record_problem(folder, "The speech models could not be loaded.", "models")
            S.link_status.record_problem(folder, "A phone was turned away: wrong pairing code.", "phone")
            shown = self.read(page)
            self.assertIn("wrong pairing code", shown)
            self.assertNotIn("speech models", shown)
            S.link_status.clear_problem(folder, "models")
            self.assertIn("wrong pairing code", self.read(page))
            S.link_status.clear_problem(folder, "phone")
            self.assertNotIn("wrong pairing code", self.read(page))
            self.assertFalse(os.path.exists(os.path.join(folder, "last-problem.txt")))


class Backlog(unittest.TestCase):
    def session(self, gpu=None):
        return S.Session(Socket(), gpu or SlowGPU(0.05), "he", [], live_interval=0.3)

    def seconds(self, n):
        return int(n * S.RATE)

    def pile(self, session, length, speech_end, pauses):
        session.buf = np.arange(self.seconds(length), dtype=np.float32)
        session.last_speech_end = self.seconds(speech_end)
        session.pauses = [self.seconds(p) for p in pauses]
        session.samples_at_last_pass = self.seconds(length)
        session.speech_end_at_last_pass = self.seconds(speech_end)

    def test_a_backlog_over_the_limit_is_cut_to_the_newest_audio_with_every_index_moved(self):
        session = self.session()
        self.pile(session, 130, 125, [50, 110, 120])
        with self.assertLogs(S.log, "WARNING") as logged:
            skipped = session.skip_backlog()
        self.assertEqual(skipped, self.seconds(100))
        self.assertEqual(len(session.buf), self.seconds(30))
        self.assertEqual(session.buf[0], self.seconds(100))
        self.assertIsNone(session.buf.base)
        self.assertEqual(session.offset, self.seconds(100))
        self.assertEqual(session.last_speech_end, self.seconds(25))
        self.assertEqual(session.pauses, [self.seconds(10), self.seconds(20)])
        self.assertEqual((session.samples_at_last_pass, session.speech_end_at_last_pass), (0, None))
        self.assertIn("100", logged.output[0])

    def test_speech_that_ended_in_the_skipped_part_is_forgotten(self):
        session = self.session()
        self.pile(session, 130, 50, [20])
        with self.assertLogs(S.log, "WARNING"):
            session.skip_backlog()
        self.assertIsNone(session.last_speech_end)
        self.assertEqual(session.pauses, [])

    def test_a_backlog_under_the_limit_changes_nothing(self):
        session = self.session()
        self.pile(session, 100, 95, [50])
        before = session.buf.copy()
        self.assertEqual(session.skip_backlog(), 0)
        self.assertTrue(np.array_equal(session.buf, before))
        self.assertEqual((session.offset, session.last_speech_end, session.pauses), (0, self.seconds(95), [self.seconds(50)]))
        self.assertEqual(session.samples_at_last_pass, self.seconds(100))

    def test_the_next_pass_reads_the_newest_audio_and_says_where_it_is(self):
        windows = []

        class Recording(SlowGPU):
            async def transcribe(self, audio, language, prompt, final, hotwords=None, gate=True, beam=None):
                windows.append((float(np.abs(audio).max()), len(audio)))
                return await super().transcribe(audio, language, prompt, final, hotwords, gate, beam)

        session = self.session(Recording(0.05))
        loud = np.concatenate([0.1 * np.sin(np.arange(self.seconds(110)) * 0.05),
                               0.4 * np.sin(np.arange(self.seconds(20)) * 0.05)])
        session.add_audio((loud * 32767).astype("<i2").tobytes())
        session.finished = True

        async def go():
            await asyncio.wait_for(session.run(), 10)

        with self.assertLogs(S.log, "WARNING"):
            asyncio.run(go())
        self.assertGreater(windows[0][0], 0.35, windows)
        first = json.loads(session.ws.sent[0])
        self.assertGreaterEqual(first["end_s"], 100)
        self.assertLessEqual(sum(n for _, n in windows), self.seconds(30))

    def after_a_live_line(self, *later, gpu=None):
        """A line on screen from 7 s of talk, then each stretch of `later`
        arriving at once, as it piles up during a slow pass. The frames sent."""
        session = self.session(gpu or SlowGPU(0.05))

        async def go():
            worker = asyncio.ensure_future(session.run())
            session.add_audio(pcm(7, 0.3))
            while not session.ws.sent:
                await asyncio.sleep(0.01)
            for seconds in later:
                before = len(session.ws.sent)
                session.add_audio(pcm(seconds, 0.3))
                while len(session.ws.sent) == before:
                    await asyncio.sleep(0.01)
            session.finished = True
            session.changed.set()
            await asyncio.wait_for(worker, 10)

        async def limited():
            await asyncio.wait_for(go(), 15)

        logging.disable(logging.WARNING)
        try:
            asyncio.run(limited())
        finally:
            logging.disable(logging.NOTSET)
        return [json.loads(text) for text in session.ws.sent]

    def test_first_live_and_late_final_report_the_same_private_window(self):
        frames = [f for f in self.after_a_live_line() if f["type"] == "text"]
        self.assertEqual([(f.get("start_s"), f["end_s"], f["final"]) for f in frames],
                         [(0, 7, False), (0, 7, True)])

    def test_only_sentence_after_quiet_starts_at_the_retained_audio(self):
        session = self.session()

        async def go():
            session.add_audio(pcm(7, 0))
            worker = asyncio.create_task(session.run())
            while session.offset == 0:
                await asyncio.sleep(0.01)
            session.add_audio(pcm(2, 0.3))
            session.finished = True
            session.changed.set()
            await worker

        asyncio.run(asyncio.wait_for(go(), 10))
        lines = [f for f in map(json.loads, session.ws.sent) if f["type"] == "text"]
        self.assertEqual([(f.get("start_s"), f["end_s"]) for f in lines], [(6.5, 9)])

    def test_a_line_on_screen_is_ended_at_a_skip_and_the_next_words_get_a_new_number(self):
        frames = self.after_a_live_line(125)
        kinds = [frame["type"] for frame in frames]
        self.assertIn("skipped", kinds)
        at = kinds.index("skipped")
        shown = [frame for frame in frames[:at] if frame["type"] == "text"]
        # 132 s waited and the newest 30 are kept; the first 7 were read.
        self.assertEqual(frames[at], {"type": "skipped", "seconds": 95, "end_s": 102.0})
        self.assertEqual(frames[at + 1], {**shown[-1], "final": True, "cut_off": True})
        after = [frame for frame in frames[at + 2:] if frame["type"] == "text"]
        self.assertEqual(after[0]["utterance"], shown[-1]["utterance"] + 1)
        self.assertGreater(after[0]["end_s"], 102)

    def test_words_are_never_changed_after_a_skip_under_the_same_number(self):
        texts = [frame for frame in self.after_a_live_line(125) if frame["type"] == "text"]
        for number in {frame["utterance"] for frame in texts}:
            ends = [frame["end_s"] for frame in texts if frame["utterance"] == number]
            self.assertLessEqual(max(ends) - min(ends), S.Session.max_utterance, "line %d" % number)

    def test_a_skip_with_nothing_on_screen_says_only_what_was_skipped(self):
        session = self.session()
        session.add_audio(pcm(130, 0.3))
        session.finished = True
        logging.disable(logging.WARNING)
        try:
            asyncio.run(asyncio.wait_for(session.run(), 10))
        finally:
            logging.disable(logging.NOTSET)
        frames = [json.loads(text) for text in session.ws.sent]
        self.assertEqual(frames[0], {"type": "skipped", "seconds": 100, "end_s": 100.0})
        self.assertEqual(next(frame for frame in frames if frame["type"] == "text")["utterance"], 0)

    def test_a_computer_20_seconds_behind_says_so_and_says_when_it_has_caught_up(self):
        behind = [frame for frame in self.after_a_live_line(40, 3, 3, 3, 3) if frame["type"] == "behind"]
        self.assertEqual(behind[0], {"type": "behind", "seconds": 40})
        self.assertEqual(behind[-1], {"type": "behind", "seconds": 0})

    def test_a_computer_that_keeps_up_never_says_it_is_behind(self):
        frames = self.after_a_live_line(*[3] * 12)
        self.assertEqual({frame["type"] for frame in frames}, {"text"})

    def test_a_cut_line_stays_in_the_context_for_the_next_pass(self):
        gpu = SlowGPU(0.05)
        gpu.context = True
        session = self.session(gpu)
        session.previous_text = "before"
        session.live_frame = {"type": "text", "utterance": 0, "text": "the train", "final": False}
        asyncio.run(session.end_skipped_line(self.seconds(100)))
        self.assertEqual(session.prompt(), "before the train")

    def test_the_last_pass_tells_the_phone_it_caught_up(self):
        session = self.session()
        session.add_audio(pcm(24, 0.3))
        session.finished = True
        asyncio.run(asyncio.wait_for(session.run(), 10))
        frames = [json.loads(text) for text in session.ws.sent]
        self.assertEqual(frames[0], {"type": "behind", "seconds": 24})
        self.assertEqual(frames[-1], {"type": "behind", "seconds": 0})

    def test_a_skip_counts_neither_the_live_words_nor_the_pauses_as_lost_speech(self):
        session = self.session()
        session.add_audio(pcm(7, 0.3) + pcm(60, 0) + pcm(65, 0.3))
        session.live_read = self.seconds(7)
        with self.assertLogs(S.log, "WARNING"):
            asyncio.run(session.end_skipped_line(session.skip_backlog()))
        self.assertEqual(json.loads(session.ws.sent[0]), {"type": "skipped", "seconds": 35, "end_s": 102.0})


class Goodbye(unittest.TestCase):
    class Phone:
        def __init__(self, hang=False):
            self.closed, self.hang = None, hang

        async def close(self, code=1000, reason=""):
            self.closed = (code, reason)
            if self.hang:
                await asyncio.Future()

    def args(self):
        return types.SimpleNamespace(host="127.0.0.1", port=1, tls_port=0, cert_dir="", live_interval=1.0)

    def run_serve(self, phones, hang=False, handler_error=None):
        handlers, exits = {}, []

        class Serve:
            def __init__(self, connection, *a, **kw):
                self.connection = connection

            async def __aenter__(self):
                return self

            async def __aexit__(self, *exc):
                return False

        async def waiting(ws, *a, **kw):
            await asyncio.Future()

        async def scenario():
            loop = asyncio.get_running_loop()
            real = loop.add_signal_handler
            if handler_error:
                loop.add_signal_handler = mock.Mock(side_effect=handler_error)
            else:
                loop.add_signal_handler = lambda sig, cb, *a: handlers.setdefault(sig, cb)
            created = []

            class Recording(Serve):
                def __init__(self, *a, **kw):
                    super().__init__(*a, **kw)
                    created.append(self)

            with mock.patch.object(S.websockets, "serve", Recording, create=True), \
                    mock.patch.object(S, "handle", waiting), \
                    mock.patch.object(S.os, "_exit", exits.append), \
                    mock.patch.object(S.logging, "shutdown", lambda: None), \
                    mock.patch.object(S, "GOODBYE_SECONDS", 0.3):
                task = asyncio.ensure_future(S.serve(self.args(), types.SimpleNamespace(name="m", unload_after=1), "t", None))
                await asyncio.sleep(0.05)
                running = [asyncio.ensure_future(created[0].connection(p)) for p in phones]
                await asyncio.sleep(0.05)
                if handler_error is None:
                    handlers[S.signal.SIGTERM]()
                await asyncio.wait_for(task, 3)
                for r in running:
                    r.cancel()
            loop.add_signal_handler = real

        asyncio.run(scenario())
        return handlers, exits

    def test_stopping_the_service_closes_every_open_phone_with_going_away_and_exits_zero(self):
        phones = [self.Phone(), self.Phone()]
        with self.assertLogs(S.log, "INFO"):
            handlers, exits = self.run_serve(phones)
        self.assertEqual([p.closed[0] for p in phones], [1001, 1001])
        self.assertEqual(exits, [0])
        self.assertEqual(set(handlers), {S.signal.SIGTERM, S.signal.SIGINT})

    def test_a_phone_that_never_answers_the_close_does_not_hold_up_the_exit(self):
        phones = [self.Phone(hang=True), self.Phone()]
        with self.assertLogs(S.log, "INFO"):
            _, exits = self.run_serve(phones)
        self.assertEqual(exits, [0])
        self.assertEqual(phones[1].closed[0], 1001)

    def test_where_signal_handlers_are_not_supported_serving_still_starts(self):
        with self.assertRaises(asyncio.TimeoutError):
            self.run_serve([], handler_error=NotImplementedError())


class CleanedOffTheLoop(unittest.TestCase):
    def test_the_cleaner_runs_off_the_event_loop_and_chunks_keep_their_order(self):
        calls, main = [], threading.get_ident()

        class Cleaner:
            def process(self, chunk):
                calls.append((round(float(chunk[0]) * 32768), threading.get_ident()))
                time.sleep(0.1)
                return chunk

        frames = [np.full(1600, level, dtype="<i2").tobytes() for level in (1000, 2000, 3000)]
        ws = PhoneSocket({"type": "hello", "token": "example-code-123"}, frames + [json.dumps({"type": "end"})])
        ticks = []

        async def scenario():
            async def tick():
                while True:
                    ticks.append(1)
                    await asyncio.sleep(0.01)

            ticker = asyncio.ensure_future(tick())
            models = SlowGPU(0.05)
            models.name, models.beam = "m", 5
            await asyncio.wait_for(S.handle(ws, models, "example-code-123", 1.0, lambda: Cleaner()), 10)
            ticker.cancel()

        with self.assertLogs(S.log, "INFO"):
            asyncio.run(scenario())
        self.assertEqual([level for level, _ in calls], [1000, 2000, 3000])
        self.assertTrue(all(thread != main for _, thread in calls), calls)
        self.assertGreater(len(ticks), 15)


class GuessingTheCode(unittest.TestCase):
    code = "example-code-123"

    def guess(self, wrong):
        return HelloSocket(json.dumps({"type": "hello", "token": self.code + str(wrong)}))

    def flood(self, count):
        sockets = [self.guess(i) for i in range(count)]

        async def run():
            await asyncio.gather(*(S.handle(ws, None, self.code, 1.0) for ws in sockets))

        started = time.monotonic()
        with mock.patch.object(S, "wrong_code_slot", 0.0), self.assertLogs(S.log, "WARNING") as logged:
            S.log.warning("start")
            asyncio.run(run())
        return sockets, logged.output, time.monotonic() - started

    def test_wrong_codes_are_answered_one_at_a_time_however_many_arrive_together(self):
        with mock.patch.object(S, "WRONG_CODE_DELAY", 0.1):
            sockets, _, seconds = self.flood(6)
        self.assertGreaterEqual(seconds, 0.45)
        self.assertTrue(all("unauthorized" in ws.sent[0] for ws in sockets))

    def test_a_flood_of_wrong_codes_fills_the_log_with_a_bounded_number_of_lines(self):
        with mock.patch.object(S, "WRONG_CODE_DELAY", 0.05):
            sockets, lines, _ = self.flood(S.MAX_QUEUED_WRONG_CODES * 4)
        refused = [line for line in lines if "wrong pairing code" in line]
        self.assertLessEqual(len(refused), S.MAX_QUEUED_WRONG_CODES + 1)
        answered = [ws.sent for ws in sockets if ws.sent]
        self.assertEqual(len(answered), len(refused))
        self.assertTrue(all("unauthorized" in sent[0] for sent in answered))

    def test_the_right_code_is_not_slowed_down_by_wrong_ones_before_it(self):
        right = HelloSocket(json.dumps({"type": "hello", "token": self.code, "language": "xx"}))

        async def run():
            await S.handle(right, None, self.code, 1.0)

        with mock.patch.object(S, "WRONG_CODE_DELAY", 5.0), \
                mock.patch.object(S, "wrong_code_slot", time.monotonic() + 10.0), \
                self.assertLogs(S.log, "WARNING"):
            started = time.monotonic()
            asyncio.run(run())
        self.assertLess(time.monotonic() - started, 1.0)
        self.assertIn("unsupported_language", right.sent[0])

    def test_the_right_code_is_accepted_while_the_wrong_code_queue_is_full(self):
        right = HelloSocket(json.dumps({"type": "hello", "token": self.code, "language": "xx"}))
        wrong = self.guess(1)

        async def run():
            await S.handle(right, None, self.code, 1.0)
            await asyncio.wait_for(S.handle(wrong, None, self.code, 1.0), 1.0)

        with mock.patch.object(S, "wrong_code_slot", time.monotonic() + 1000.0), self.assertLogs(S.log, "WARNING"):
            asyncio.run(run())
        self.assertIn("unsupported_language", right.sent[0])
        self.assertEqual(wrong.sent, [])
        self.assertEqual(wrong.close_timeout, S.REFUSED_GOODBYE_WAIT)


class SessionLimit(unittest.TestCase):
    def hello(self):
        return PhoneSocket({"type": "hello", "token": "example-code-123"}, [json.dumps({"type": "end"})])

    def test_a_paired_phone_past_the_limit_is_told_the_computer_is_busy_and_no_session_starts(self):
        ws = self.hello()
        with mock.patch.object(S, "open_sessions", S.MAX_SESSIONS), \
                mock.patch.object(S, "Session") as session, self.assertLogs(S.log, "WARNING"):
            asyncio.run(asyncio.wait_for(S.handle(ws, NamesGPU(), "example-code-123", 1.0), 5))
        self.assertEqual([json.loads(t)["code"] for t in ws.sent], ["busy"])
        session.assert_not_called()

    def test_a_flood_of_busy_refusals_adds_a_bounded_number_of_log_lines_with_a_count(self):
        sockets = [self.hello() for _ in range(50)]

        async def run():
            for ws in sockets:
                await S.handle(ws, NamesGPU(), "example-code-123", 1.0)

        with mock.patch.object(S, "open_sessions", S.MAX_SESSIONS), \
                mock.patch.object(S, "busy_logged_at", None), \
                mock.patch.object(S, "busy_refused", 0), \
                self.assertLogs(S.log, "WARNING") as logged:
            S.log.warning("start")
            asyncio.run(run())
            self.assertLessEqual(len(logged.output), 3)
            clock = time.monotonic() + S.BUSY_LOG_EVERY + 1
            with mock.patch.object(S.time, "monotonic", lambda: clock):
                asyncio.run(S.handle(self.hello(), NamesGPU(), "example-code-123", 1.0))
        self.assertTrue(all(json.loads(ws.sent[0])["code"] == "busy" for ws in sockets))
        self.assertIn("50", logged.output[-1])

    def test_a_session_that_ends_gives_its_place_back(self):
        before = S.open_sessions
        ws = self.hello()
        with self.assertLogs(S.log, "INFO"):
            asyncio.run(asyncio.wait_for(S.handle(ws, NamesGPU(), "example-code-123", 1.0), 5))
        self.assertEqual(S.open_sessions, before)
        self.assertEqual(json.loads(ws.sent[0])["type"], "ready")


if __name__ == "__main__":
    unittest.main()
