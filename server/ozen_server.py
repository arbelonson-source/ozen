"""Ozen home server: live Hebrew captions from a GPU on the home network.

The phone streams its microphone here as 16 kHz mono PCM16 over one
WebSocket and gets back the words as they form, then the final line for
each utterance. The rules mirror the phone's own Whisper engine
(Sources/OzenPlatform/WhisperKitEngine.swift) so a line looks the same
whichever does the work: speech detection decides where an utterance
starts and ends, a 0.7 s pause ends it, 28 s is the most one pass hears
(cut at the quietest moment of the last 2 s), and while someone is still
talking the utterance is decoded again every `live_interval` seconds.
A GPU makes those passes fast enough to run far more often than a
phone can, and leaves room for what the phone can't afford.

Protocol, version 1. Text frames are JSON, binary frames are audio.
  phone -> server
    {"type": "hello", "version": 1, "token": "...", "language": "he",
     "vocabulary": ["Ruti", ...], "purpose": "check" | "captions" | "report",
     "client": "Ozen 0.2.36 (36), iOS 18.2",
     "beam": 5}                               first frame, required; beam
                                              (1-10) is optional, the
                                              finished-line beam the phone's
                                              Settings slider picked
    <binary>                                  PCM16 little-endian, 16 kHz, mono
    {"type": "vocabulary", "terms": [...]}    the names list changed
    {"type": "end"}                           no more audio; finish the line
    {"type": "report", "text": "..."}         a diagnostics report to keep
                                              in reports/ (answered with
                                              {"type": "report_saved"})
  server -> phone
    {"type": "ready", "model": "...", "version": 1}
      Also carries "server": the release the computer's setup installed
      (the VERSION file beside this one, "dev" without it), so a phone can
      say when the setup should be run again.
      Sent again every 10 s to a captions session while models loaded on
      demand are still on their way, so the phone does not give up.
    {"type": "error", "code": "unauthorized" | "bad_request" | "unsupported_language"
                              | "transcription_failed" | "models_unavailable"
                              | "report_not_saved" | "busy",
     "detail": "..."}
      "transcription_failed" and "models_unavailable" come after "ready",
      just before the server closes with 1011, so the phone can say the
      computer answered but could not caption instead of calling it
      unreachable. "report_not_saved" answers a report the computer had no
      room for; the session goes on.
    {"type": "text", "utterance": 7, "text": "...", "final": false,
     "confidence": 0.93, "end_s": 12.4,
     "segments": [{"text": "...", "no_speech": 0.02, "logprob": -0.3, "compression": 1.4}]}
    {"type": "skipped", "seconds": 95, "end_s": 102.0}
      This computer transcribes slower than people talk, and that much
      unread speech (by the energy detector) was skipped by `end_s`. A line
      still changing on the phone gets its final right after this, with the
      words it showed, and the next words come under a new number.
    {"type": "behind", "seconds": 24}
      That much speech waits unread, sent from 20 s up and again when it
      changes; 0 once it has caught up.
      A phone from before these two ignores them.
  `end_s` is where in the session's audio the pass ended, in seconds, so
  a client can measure how long after the words were said they arrived.
  `segments` is every piece of the pass with Whisper's own numbers, so the
  phone can run its hallucination checks (WhisperResultFilter) on them.
"""
import argparse
import asyncio
import bisect
import concurrent.futures
import contextlib
import gc
import hmac
import json
import logging
import logging.handlers
import math
import os
import re
import shlex
import signal
import sys
import threading
import time
import traceback
import unicodedata

try:
    import resource
except ImportError:
    resource = None

import numpy as np
import websockets
from faster_whisper import WhisperModel
from faster_whisper.utils import download_model
from faster_whisper.vad import VadOptions, get_speech_timestamps
import link_status

RATE = 16_000
# The energy detector's rates are per reading, so it reads 688 samples at a
# time (43 ms, about what the iPhone's microphone hands over at 48 kHz, and
# what an Android phone reads) whatever size of frames the phone sends.
DETECTOR_BLOCK = 688
PROTOCOL_VERSION = 1
SERVER_RELEASE = link_status.server_release()
# Direction marks the ivrit.ai model puts at some line starts; they hide a
# name from the phone's alerts (see HebrewText.directionMarks).
DIRECTION_MARKS = re.compile("[\u200e\u200f\u202a-\u202e\u2066-\u2069\u061c]")
log = logging.getLogger("ozen")


class EnergyVoiceDetector:
    """Port of Sources/OzenKit/EnergyVoiceDetector.swift, same constants."""

    def __init__(self, ratio=2.5, steady_ratio=2.0):
        self.absolute = 0.001
        self.ratio = ratio
        self.steady_ratio = steady_ratio
        self.swing_rate = 0.02
        self.fall = 0.3
        self.rise = 0.02
        self.max_floor = 0.02
        self.floor = 0.0004
        self.window = 48_000
        self.recent_rise = 0.05
        self.swing = 2.0
        self.recent = []
        self.recent_samples = 0
        self.digital_silence = 1e-6

    def _ratio_now(self):
        steady = 20 * math.log10(self.steady_ratio)
        swinging = 20 * math.log10(max(self.ratio, self.steady_ratio))
        db = min(max(steady + self.swing, steady), swinging)
        return 10 ** (db / 20)

    def threshold(self):
        return max(self.absolute, self.floor * self._ratio_now())

    def is_speech(self, chunk):
        level = float(np.sqrt(np.mean(np.square(chunk)))) if len(chunk) else 0.0
        # Digital silence is a dropout, not the room going quiet; see the
        # Swift original.
        if not math.isfinite(level) or level < self.digital_silence:
            return False
        self._follow_recent(level, len(chunk))
        speech = level > self.threshold()
        if not speech:
            if level < self.floor:
                self.floor += (level - self.floor) * self.fall
            else:
                self.floor += (level - self.floor) * self.rise
            self.floor = min(self.floor, self.max_floor)
        return speech

    def _follow_recent(self, level, n):
        if n <= 0:
            return
        self.recent.append((level, n))
        self.recent_samples += n
        while self.recent and self.recent_samples - self.recent[0][1] >= self.window:
            self.recent_samples -= self.recent.pop(0)[1]
        if self.recent_samples < self.window:
            return
        levels = sorted(l for l, _ in self.recent)
        quietest = levels[0]
        if quietest > 0 and len(levels) >= 5:
            swing = 20 * math.log10(levels[len(levels) // 5] / quietest)
            self.swing += (swing - self.swing) * self.swing_rate
        if quietest > self.floor:
            self.floor += (quietest - self.floor) * self.recent_rise
            self.floor = min(self.floor, self.max_floor)


def quietest_point(samples, end, look_back, frame):
    """Port of UtteranceCut.quietestPoint."""
    end = min(max(end, 0), len(samples))
    start = max(0, end - max(look_back, 0))
    if frame <= 1 or end - start < frame:
        return end
    step = frame // 2
    best, best_energy, i = end, math.inf, start
    while i + frame <= end:
        e = float(np.sum(np.square(samples[i:i + frame])))
        if e <= best_energy:
            best_energy, best = e, i + step
        i += step
    return best


SPEECH_OPTIONS = VadOptions(min_silence_duration_ms=100, speech_pad_ms=0)


MIN_VOICE_SECONDS = 0.2
LOAD_RETRY_SECONDS = 60
PORT_TAKEN_EXIT = 5
problem_dir = None
# What the models load in when the card is short of memory for the
# --compute-type asked: int8 weights, float16 sums, about a third less of
# the card than float16.
SMALLER_COMPUTE_TYPE = "int8_float16"
IDLE_CHECK_SECONDS = 30
# Speech work has threads of its own. asyncio.to_thread's shared pool adds
# threads for as long as it runs, up to the processors plus 4, and on Linux
# each keeps memory of its own: two hours of two phones took the server from
# 26 threads and 283 MB to 38 and 472, still climbing. Passes run one at a
# time per model and there are two models; the voice check takes SILERO_LOCK.
PASS_THREADS = concurrent.futures.ThreadPoolExecutor(max_workers=2, thread_name_prefix="ozen-pass")
VOICE_THREAD = concurrent.futures.ThreadPoolExecutor(max_workers=1, thread_name_prefix="ozen-voice")
# A phone gives up on a computer that answers nothing for 35 s of speech.
PHONE_GIVES_UP_AFTER = 35.0
STILL_LOADING_EVERY = 10.0
# How long the general model stays on the card after the last phone that
# needed it, when --unload-after doesn't say: most phones speak Hebrew.
GENERAL_IDLE_MINUTES = 10
# The names go to the model twice, as the prompt and as hotwords, and
# Whisper reads both and the caption out of one 448-token context. A
# 28 s line can take 220 tokens by itself, so each copy of the names
# gets half of the rest. At 200 for the prompt alone (hotwords uncut),
# 60 names filled 422 tokens and cut 98 of 120 short FLEURS sentences
# (WER 20% -> 70%, accuracy night bench 2026-09-29).
NAMES_TOKENS = 100


SILERO_LOCK = threading.Lock()


def speech_stamps(audio):
    """Where Silero hears a voice in `audio`. One call at a time: the voice
    gate and the line-end check run it from different threads."""
    with SILERO_LOCK:
        return get_speech_timestamps(audio, SPEECH_OPTIONS)


def voice_samples(audio):
    """How many samples of `audio` the Silero voice detector hears as a voice.

    The energy detector that cuts lines passes a pot put down or a
    running tap as loudly as a word, and the ivrit.ai models turn that
    into confident Hebrew. A line with almost no voice in it is dropped
    before the model sees it (measured in accuracy/bench_gate.py)."""
    stamps = speech_stamps(audio)
    return sum(t["end"] - t["start"] for t in stamps)


def model_path(name):
    """Where a model already downloaded sits, so it loads without asking
    the Hugging Face Hub for a newer one: with the internet down and the
    home network up, that question took 135 s per model to give up, and
    the phone waited for both. A model not downloaded yet (the first
    start) or a folder named directly is left to faster-whisper as before,
    and so is a first download cut off before its weights arrived: the Hub
    library hands back that folder too, and loading it failed at every
    start instead of finishing the download."""
    try:
        path = download_model(name, local_files_only=True)
    except Exception:
        return name
    needed = ("model.bin", "config.json", "tokenizer.json")
    return path if all(os.path.isfile(os.path.join(path, part)) for part in needed) else name


def lacks_voice(audio, gate):
    """Under `gate` of the line is voice, and not even a short word's worth.

    The share alone would drop a sentence that clatter kept the line open
    around for half a minute; household noise measured zero voice."""
    voiced = voice_samples(audio)
    return voiced / max(len(audio), 1) < gate and voiced < MIN_VOICE_SECONDS * RATE


def speech_gain(audio, target_peak=0.5, maximum_gain=100.0):
    """Port of Sources/OzenKit/SpeechGain.swift: a voice across the room,
    brought up to a common level, gave fewer mistakes (51.3 -> 49.6% of
    words wrong; 86.5 -> 84.9% 8 dB quieter) and changed nothing up close."""
    magnitudes = np.abs(audio[::4])
    magnitudes = np.sort(magnitudes[np.isfinite(magnitudes)])
    if len(magnitudes) == 0:
        return audio
    loud = magnitudes[min(len(magnitudes) - 1, int(len(magnitudes) * 0.999))]
    if loud <= 0:
        return audio
    gain = min(max(target_peak / loud, 1.0), maximum_gain)
    if gain <= 1:
        return audio
    return np.clip(audio * gain, -1, 1).astype(np.float32)


def pairing_code(raw):
    """The code as run.cmd hands it over. Notepad saving pairing-code again can
    put a byte-order mark in front, and `set /p` reads it in the console's code
    page, so it arrives as three stray letters rather than U+FEFF. Codes are
    ASCII, so anything else in front is dropped."""
    return re.sub(r"^[^\x21-\x7e]+", "", raw.strip())


def score(value, digits):
    """A score as the phone can read it. JSON has no NaN or infinity, and
    the phone drops a whole frame that holds one, and the line with it.
    An unknown score is left out; the phone then keeps the words, as this
    server does."""
    if math.isnan(value):
        return None
    return round(max(min(value, 1e6), -1e6), digits)


def front_terms(terms, count_tokens, budget):
    """The words from the top of the list that fit `budget` tokens.
    faster-whisper keeps the END of a prompt that is too long, which would
    drop the names the family put first; cutting here keeps those."""
    kept = []
    for term in terms:
        if count_tokens(", ".join(kept + [term]) + ".") > budget:
            break
        kept.append(term)
    return kept


MAX_TERMS = 200
MAX_TERM_LENGTH = 64  # the phones keep a name to 40 characters


def clean_vocabulary(terms):
    """The names a phone sent, made safe to tokenize: no lone surrogates or
    control characters, trimmed, no blanks or repeats, each cut to
    MAX_TERM_LENGTH, at most MAX_TERMS of them."""
    if not isinstance(terms, list):
        return []
    cleaned = []
    for term in terms:
        text = "".join(" " if ch.isspace() else ch for ch in str(term)
                       if ch.isspace() or unicodedata.category(ch) not in ("Cc", "Cs"))
        text = text.strip()[:MAX_TERM_LENGTH].strip()
        if text and text not in cleaned:
            cleaned.append(text)
        if len(cleaned) >= MAX_TERMS:
            break
    return cleaned


class PassTooSlow(Exception):
    pass


class Transcriber:
    """The models on the GPU, shared by every connection, one pass at a time.

    `final_model`, when given, writes each finished line while `model`
    keeps up with the live ones. On the owner's 2080 Ti the full
    large-v3 made ~15% fewer mistakes than Turbo with a TV loud in the
    room or the speaker across it (36.7% -> 31.1%, 49.3% -> 45.9%) and
    the same in a quiet one, at four times the cost: worth it once per
    line, not three times a second."""

    # A pass that outlasts its allowance is stuck, not slow. The allowance is
    # per attempt, max(floor, factor x the audio length), times the attempts
    # the pass may make (a finished line retries up to three temperatures).
    # A graphics card runs a pass in well under real time, so 4x is generous;
    # a processor can run large-v3 at several times real time, so it gets 30x.
    # The first pass of each kind loads the card's kernels: a large floor.
    pass_floor_seconds = 60.0
    first_pass_floor_seconds = 600.0
    pass_audio_factor = 4.0
    cpu_pass_audio_factor = 30.0
    final_attempts = 3
    restart_pause_seconds = 600.0
    device = "cuda"
    warmed = frozenset()
    final_failures = 0
    final_failures_before_exit = 10
    stuck = None
    stuck_watch = None
    hang_marker = os.path.join(os.path.dirname(os.path.abspath(__file__)), "last-hang-restart")

    def __init__(self, model, device, compute_type, beam, context, final_model=None, speech_gate=0.0):
        self.speech_gate = speech_gate
        self.device = device
        self.compute_type = compute_type
        self.name = model if not final_model else f"{model} + {final_model}"
        self.model = WhisperModel(model_path(model), device=device, compute_type=compute_type)
        self.final_model = WhisperModel(model_path(final_model), device=device, compute_type=compute_type) if final_model else self.model
        self.beam = beam
        self.context = context
        self.lock = asyncio.Lock()
        tokenizer = getattr(self.final_model, "hf_tokenizer", None)
        self.count_tokens = (lambda text: len(tokenizer.encode(text, add_special_tokens=False).ids)) if tokenizer \
            else (lambda text: len(text) // 2)
        self.failures = 0
        self.failures_before_exit = 3
        self.model_ran = False

    def refuse_while_stuck(self):
        if self.stuck is not None and self.stuck.done():
            self.stuck = None
        if self.stuck is not None:
            raise PassTooSlow("an earlier pass is still stuck on the model")

    async def transcribe(self, audio, language, prompt, final, hotwords=None, gate=True, beam=None, fall_back=True):
        self.refuse_while_stuck()
        async with self.lock:
            self.refuse_while_stuck()
            ran = final
            try:
                result = await self._pass(audio, language, prompt, final, hotwords, gate, beam)
            except PassTooSlow:
                raise
            except Exception as error:
                if not (final and fall_back):
                    self._failed()
                    raise
                # The stronger finished-line model can fail alone (out of
                # graphics-card memory) while live passes work: every line
                # then ended the session, and the live passes kept the count
                # below a restart for good. The live model finishes the line
                # instead; only a card that fails both counts toward a restart.
                self.final_failures += 1
                if self.final_failures == 1:
                    log.warning("a finished-line pass failed (%s); finishing lines with the live model until "
                                "it works again", error)
                ran = False
                if self.final_failures >= self.final_failures_before_exit:
                    log.critical("%d finished-line passes failed in a row; exiting to restart", self.final_failures)
                    logging.shutdown()
                    os._exit(3)
                # The failed pass's frames hold its encoder output on the
                # card, and the live model needs that room.
                traceback.clear_frames(error.__traceback__)
            if ran != final:
                try:
                    result = await self._pass(audio, language, prompt, False, hotwords, gate, beam)
                except PassTooSlow:
                    raise
                except Exception:
                    self._failed()
                    raise
            # Only a pass that reached the model says the card works: noise
            # the voice gate drops never touches it, and resetting on those
            # kept a broken card below the limit in a noisy room for good.
            if self.model_ran:
                self.failures = 0
                self.warmed = self.warmed | {ran}
                if ran and self.final_failures:
                    log.info("the finished-line model works again after %d lines the live model finished",
                             self.final_failures)
                    self.final_failures = 0
            return result

    async def _pass(self, audio, language, prompt, final, hotwords, gate, beam):
        work = asyncio.get_running_loop().run_in_executor(
            PASS_THREADS, self._run, audio, language, prompt, final, hotwords, gate, beam)
        limit = self.pass_allowance(len(audio) / RATE, final)
        deadline = time.monotonic() + limit
        try:
            await self._wait_or_restart(work, limit)
            return await asyncio.shield(work)
        except asyncio.CancelledError:
            # A thread can't be stopped. When the phone that asked hangs
            # up mid-pass, the lock is held until the pass ends anyway:
            # released at once, the next pass shared the card with it.
            with contextlib.suppress(PassTooSlow):
                await self._wait_or_restart(work, deadline - time.monotonic())
            if work.done() and not work.cancelled():
                work.exception()
            raise

    def _failed(self):
        self.failures += 1
        if self.failures >= self.failures_before_exit:
            # A broken CUDA context fails every pass from here on while
            # the process looks alive; exiting lets run.cmd (or run.sh) start a
            # fresh one instead of every phone staying on its own model.
            log.critical("%d passes failed in a row; exiting to restart", self.failures)
            logging.shutdown()
            os._exit(3)

    def pass_allowance(self, seconds, final):
        factor = self.pass_audio_factor if self.device.startswith("cuda") else self.cpu_pass_audio_factor
        floor = self.pass_floor_seconds if final in self.warmed else self.first_pass_floor_seconds
        return (self.final_attempts if final else 1) * max(floor, factor * seconds)

    def restarted_for_a_hang_lately(self):
        try:
            with open(self.hang_marker) as marker:
                ago = time.time() - float(marker.read())
        except (OSError, ValueError):
            return False
        return -self.restart_pause_seconds < ago < self.restart_pause_seconds

    def pause_left(self):
        try:
            with open(self.hang_marker) as marker:
                ago = time.time() - float(marker.read())
        except (OSError, ValueError):
            return 0.0
        if ago < 0:
            return self.restart_pause_seconds
        return min(max(self.restart_pause_seconds - ago, 0.0), self.restart_pause_seconds)

    async def restart_if_still_stuck(self, work):
        await asyncio.sleep(self.pause_left())
        if not work.done():
            log.critical("a pass is still stuck after the pause; exiting to restart")
            self.note_hang_restart()
            self.restart_process()

    def note_hang_restart(self):
        try:
            with open(self.hang_marker, "w") as marker:
                marker.write(str(time.time()))
        except OSError as error:
            log.warning("could not note the restart (%s)", error)

    async def _wait_or_restart(self, work, seconds):
        done, _ = await asyncio.wait({work}, timeout=max(seconds, 0))
        if not done:
            if self.restarted_for_a_hang_lately():
                # Restarting again would loop: the phone sends the same
                # speech and it hangs the same way. Fail this pass instead.
                log.critical("a pass has run for over its allowance, but the server restarted for a hang less than "
                             "%d minutes ago; NOT restarting again, failing this pass", self.restart_pause_seconds // 60,
                             extra={"pairing_notice": "Transcription took too long. Ozen skipped this attempt. Try again in a moment."})
                work.add_done_callback(lambda finished: finished.cancelled() or finished.exception())
                self.stuck = work
                self.stuck_watch = asyncio.ensure_future(self.restart_if_still_stuck(work))
                raise PassTooSlow("the pass ran over its allowance")
            # A stuck CUDA thread can't be stopped and keeps the card and
            # this lock for good, while pings still look healthy: restart
            # the whole process instead.
            log.critical("a pass has run for over its allowance; exiting to restart")
            self.note_hang_restart()
            self.restart_process()
            await asyncio.wait({work})

    def restart_process(self):
        logging.shutdown()
        os._exit(3)

    def _run(self, audio, language, prompt, final, hotwords=None, gate=True, beam=None):
        self.model_ran = False
        if gate and self.speech_gate and lacks_voice(audio, self.speech_gate):
            return "", None, []
        model = self.final_model if final else self.model
        segments, _ = model.transcribe(
            speech_gain(audio), language=language, task="transcribe",
            beam_size=(beam or self.beam) if final else 1,
            temperature=[0.0, 0.2, 0.4] if final else 0.0,
            condition_on_previous_text=False, without_timestamps=True,
            # The names list both as the prompt and as hotwords, which are
            # put back in front of every window: 57 of 128 rare names right
            # vs 49 with the prompt alone, WER 7.4 vs 7.5, nothing more
            # read out of silence (accuracy/bench_hot.py).
            initial_prompt=prompt or None, hotwords=hotwords or None, vad_filter=False,
            compression_ratio_threshold=2.4, log_prob_threshold=-1.0,
            no_speech_threshold=0.6)
        kept, logprobs, pieces = [], [], []
        for s in segments:
            piece = DIRECTION_MARKS.sub("", s.text).strip()
            if piece:
                pieces.append({"text": piece, "no_speech": score(s.no_speech_prob, 4),
                               "logprob": score(s.avg_logprob, 4), "compression": score(s.compression_ratio, 3)})
            if s.no_speech_prob > 0.6 and s.avg_logprob < -1.0:
                continue
            if s.compression_ratio > 2.4:
                continue
            # The mark-free text the phone is sent: stripped of spaces only,
            # "\u200f word" kept its space after the mark, and the line read
            # "first  word" with two.
            t = piece
            if t:
                kept.append(t)
                logprobs.append(s.avg_logprob)
        text = DIRECTION_MARKS.sub("", " ".join(kept)).strip()
        confidence = None
        mean = sum(logprobs) / len(logprobs) if logprobs else math.nan
        if not math.isnan(mean):
            confidence = min(max(math.exp(mean), 0.0), 1.0)
        self.model_ran = True
        return text, confidence, pieces


def smaller_compute_type(error, device, compute_type):
    """What to load the models in again after `error` failed them in
    `compute_type`, or None. A card another program held part of ran out
    of memory for the float16 models, at load or on their first pass, and
    every phone fell back to its own, weaker model. Any other failure, or
    models already in int8 or on the processor, would fail the same way
    again."""
    reason = str(error)
    if device == "cpu" or compute_type.startswith("int8"):
        return None
    if "out of memory" not in reason.lower() and "ALLOC_FAILED" not in reason:
        return None
    log.warning("the graphics card is short of memory for the speech models in %s (%s); loading them in %s, "
                "which takes about a third less of it", compute_type, reason, SMALLER_COMPUTE_TYPE)
    return SMALLER_COMPUTE_TYPE


def in_use(transcriber, compute_type):
    log.info("the speech models run in %s", compute_type)
    return transcriber


def load_fitting(load, device, compute_type):
    """`load(compute_type)`, which builds and warms the models, once more
    in SMALLER_COMPUTE_TYPE if the card was short of memory for them."""
    try:
        return in_use(load(compute_type), compute_type)
    except Exception as error:
        smaller = smaller_compute_type(error, device, compute_type)
        if smaller is None:
            raise
    # Out here the failed load's traceback is gone, and with it the models
    # it built before the card filled up; the sweep frees any caught in a
    # cycle, so the smaller ones get the whole room.
    gc.collect()
    return in_use(load(smaller), smaller)


async def load_fitting_async(load, device, compute_type):
    """load_fitting for a `load` that is a coroutine function."""
    try:
        return in_use(await load(compute_type), compute_type)
    except Exception as error:
        smaller = smaller_compute_type(error, device, compute_type)
        if smaller is None:
            raise
    gc.collect()
    return in_use(await load(smaller), smaller)


def load_models(args):
    """Builds the Transcriber the command line asks for and warms both
    models past the voice gate, as startup does, so the first sentence a
    phone sends isn't the slow one. Runs in a worker thread."""
    def load(compute_type):
        transcriber = Transcriber(args.model, args.device, compute_type, args.beam, args.context,
                                  args.final_model or None, args.speech_gate)
        for final in (False, True):
            transcriber._run(np.zeros(RATE, dtype=np.float32), "he", None, final, gate=False)
        return transcriber

    return load_fitting(load, args.device, args.compute_type)


def load_general(args):
    """The general model for phones whose people speak another language than
    Hebrew: the Hebrew models are trained for Hebrew alone. Finished lines
    use it too, as the stronger --final-model is Hebrew's. Runs in a worker
    thread, like load_models. It is not promised for Amharic: the same weights
    scored a 197% word error rate on Amharic in plain whisper.cpp (added
    words count too), and the server was never measured on Amharic."""
    def load(compute_type):
        transcriber = Transcriber(args.general_model, args.device, compute_type, args.beam, args.context,
                                  None, args.speech_gate)
        for final in (False, True):
            transcriber._run(np.zeros(RATE, dtype=np.float32), "en", None, final, gate=False)
        return transcriber

    return load_fitting(load, args.device, args.compute_type)


def speaks_hebrew(language):
    return str(language).lower().split("-")[0] in ("he", "iw")


# The codes faster-whisper accepts (its tokenizer's list); it raises
# ValueError for any other. Kept here so a hello can be checked without
# loading the model library.
WHISPER_LANGUAGES = frozenset(
    "af am ar as az ba be bg bn bo br bs ca cs cy da de el en es et eu fa fi fo fr gl gu ha haw he hi hr ht hu hy "
    "id is it ja jw ka kk km kn ko la lb ln lo lt lv mg mi mk ml mn mr ms mt my ne nl nn no oc pa pl ps pt ro ru "
    "sa sd si sk sl sn so sq sr su sv sw ta te tg th tk tl tr tt uk ur uz vi yi yo zh yue".split())


def whisper_language(value):
    """The Whisper code a hello's language names ("he-IL" and the old "iw"
    are "he"), or None when it names none Whisper has."""
    if not isinstance(value, str):
        return None
    code = value.strip().lower().replace("_", "-").split("-")[0]
    code = "he" if code == "iw" else code
    return code if code in WHISPER_LANGUAGES else None


class OnDemandTranscriber:
    """The models, loaded only while a phone uses them (--unload-after).

    Loading takes several seconds and the phone waits 5 for "ready", so
    the connection is answered at once and loading starts with a captions
    hello (a check or a report sends no sound and loads nothing); sound
    that arrives meanwhile waits in the session's buffer. After
    `unload_after` seconds with no phone connected and no pass running,
    the models leave the graphics card, so a computer that also runs
    other things only gives the card to Ozen while it captions. A load
    that fails even in SMALLER_COMPUTE_TYPE (the card is full) fails that
    session, which the phone answers by using its own model, and the next
    phone tries again."""

    def __init__(self, load, name, beam, unload_after, context=False, clock=time.monotonic):
        self._load = load
        self.name = name
        self.beam = beam
        self.context = context
        self.unload_after = unload_after
        self._clock = clock
        self._loaded = None
        self._loading = None
        self.connections = 0
        self.last_used = clock()

    @property
    def count_tokens(self):
        if self._loaded is not None:
            return self._loaded.count_tokens
        return lambda text: len(text) // 2

    @property
    def still_loading(self):
        return self._loaded is None and self._loading is not None and not self._loading.done()

    def prepare(self):
        if self._loaded is None and self._loading is None:
            log.info("loading the speech models for a phone")
            started = time.monotonic()

            def load():
                try:
                    transcriber = self._load()
                except Exception as error:
                    # The traceback holds the frames that were building the
                    # models; kept, a model loaded before the card filled up
                    # stays on it until Python's next cycle sweep.
                    raise error.with_traceback(None)
                log.info("models loaded and warmed in %.1f s", time.monotonic() - started)
                return transcriber

            loading = asyncio.ensure_future(asyncio.to_thread(load))
            loading.add_done_callback(self._load_finished)
            self._loading = loading
        return self._loading

    def _load_finished(self, loading):
        if self._loading is not loading:
            return
        if loading.cancelled() or loading.exception() is not None:
            self._loading = None
            return
        self._loaded, self._loading = loading.result(), None
        self.last_used = self._clock()
        self._load_ok()

    def _load_ok(self):
        failed_loads.discard(id(self))
        if not failed_loads:
            problem_gone("models", "critical")

    async def loaded(self):
        if self._loaded is not None:
            return self._loaded
        loading = self.prepare()
        try:
            transcriber = await asyncio.shield(loading)
        except Exception as error:
            if self._loading is loading:
                self._loading = None
            error.models_unavailable = True
            failed_loads.add(id(self))
            log.error("could not load the speech models (%s); the phone uses its own model until they can", error)
            note_problem(MODELS_UNAVAILABLE, "models")
            raise
        if self._loading is loading:
            self._loaded, self._loading = transcriber, None
        self._load_ok()
        return transcriber

    async def transcribe(self, *args, **kwargs):
        transcriber = await self.loaded()
        self.last_used = self._clock()
        try:
            return await transcriber.transcribe(*args, **kwargs)
        finally:
            self.last_used = self._clock()

    def opened(self):
        self.connections += 1
        self.last_used = self._clock()

    def closed(self):
        self.connections = max(0, self.connections - 1)
        self.last_used = self._clock()

    def unload_if_idle(self):
        if self._loaded is None or self.connections or self._loaded.lock.locked():
            return False
        if self._clock() - self.last_used < self.unload_after:
            return False
        self._loaded = None
        gc.collect()
        log.info("speech models unloaded after %.0f idle minutes", self.unload_after / 60)
        return True


async def unload_when_idle(models, every=IDLE_CHECK_SECONDS):
    while True:
        await asyncio.sleep(every)
        models.unload_if_idle()


class Session:
    pause = 0.7  # same as the phone (WhisperKitEngine.pauseSeconds), measured there
    trailing_pad = 0.3
    leading_keep = 0.5
    max_utterance = 28.0
    cut_look_back = 2.0
    cut_frame = 0.05
    # How far past the energy detector's last speech Silero may keep a line
    # going: a voice it never hears again (a quiet TV) must not hold it.
    quiet_voice_most = 3.0
    # How much before the line's end Silero is given, to settle on the voice
    # before it judges where it stops. Over the 36 FLEURS Hebrew clips it
    # then agreed with a read of the whole buffer within 0.06 s.
    quiet_lead = 5.0
    # About four of the longest lines. A computer that keeps up has a second
    # or two waiting; two minutes means it transcribes slower than real time
    # and every caption is later than the last. Past the limit the oldest
    # audio is dropped down to the target, a little over one longest line,
    # so the next pass still gets a whole window of the newest speech.
    max_backlog = 120.0
    backlog_target = 30.0
    # Speech not read yet from which the phone is told, and below which it is
    # told that it is over. A pass on a card that keeps up takes a second.
    behind_from = 20.0
    behind_until = 10.0
    behind_step = 5.0

    def __init__(self, ws, transcriber, language, vocabulary, live_interval, enhancer=None, beam=None):
        self.ws = ws
        self.beam = beam
        self.enhancer = enhancer
        self.t = transcriber
        self.language = language
        self.vocabulary = vocabulary
        self.live_interval = live_interval
        # A fifth lower than the default, as the phone cuts for Whisper
        # (EnergyVoiceDetector.forWhisperLines, measured there).
        self.detector = EnergyVoiceDetector(ratio=2.0, steady_ratio=1.6)
        self.buf = np.zeros(0, dtype=np.float32)
        # Received but not read by the detector yet: less than one reading.
        self.unread = np.zeros(0, dtype=np.float32)
        self.offset = 0
        self.last_speech_end = None
        # The same from the energy detector alone, counted from the start of
        # the session, so cutting the buffer leaves it right.
        self.detector_speech_end = 0
        # Where speech stopped for a pause before more of it came, in case
        # the loop was busy with a pass all through the pause.
        self.pauses = []
        self.finished = False
        self.samples_at_last_pass = 0
        self.speech_end_at_last_pass = None
        self.utterance = 0
        self.previous_text = ""
        self.changed = asyncio.Event()
        self.lines = 0
        self.empty_finals = 0
        self.left_to_phone = 0
        self.final_seconds = []
        # How long after the pause ended each finished pass could start:
        # the audio that piled up past the pause while the GPU was busy.
        self.final_lag_seconds = []
        self.skipped_samples = 0
        # Absolute ends of detected blocks still in buf, so a skip can
        # count speech without running the detector over the backlog again.
        self.speech_blocks = []
        # The last frame of a line still changing on the phone's screen, and
        # where in buf the pass behind it ended.
        self.live_frame = None
        self.live_read = 0
        self.behind_told = 0

    def decode(self, pcm16: bytes):
        # A frame cut mid-sample (the phone always sends whole ones) loses
        # its odd byte, not the whole session.
        pcm16 = pcm16[:len(pcm16) - len(pcm16) % 2]
        return np.frombuffer(pcm16, dtype="<i2").astype(np.float32) / 32768.0

    def clean(self, pcm16: bytes):
        chunk = self.decode(pcm16)
        return chunk if self.enhancer is None else self.enhancer.process(chunk)

    def add_audio(self, pcm16: bytes):
        self.add_chunk(self.clean(pcm16))

    def add_chunk(self, chunk):
        # The phone sends whatever it has (Android 100 ms frames); the
        # detector reads DETECTOR_BLOCK samples at a time, carrying what
        # is left of a frame over to the next one. An odd-sized reading
        # at the end of each frame moved where speech started and stopped.
        self.buf = np.concatenate([self.buf, chunk])
        self.unread = np.concatenate([self.unread, chunk])
        start = len(self.buf) - len(self.unread)
        whole = len(self.unread) - len(self.unread) % DETECTOR_BLOCK
        for i in range(0, whole, DETECTOR_BLOCK):
            if self.detector.is_speech(self.unread[i:i + DETECTOR_BLOCK]):
                if self.last_speech_end is not None and start + i - self.last_speech_end >= int(self.pause * RATE):
                    self.pauses.append(self.last_speech_end)
                self.last_speech_end = start + i + DETECTOR_BLOCK
                self.detector_speech_end = self.offset + self.last_speech_end
                self.speech_blocks.append(self.detector_speech_end)
        self.unread = self.unread[whole:].copy()
        self.changed.set()

    def skip_backlog(self):
        """Drops the oldest unprocessed audio when more than max_backlog
        seconds wait, keeping the newest backlog_target seconds. Only
        between passes: a pass in progress holds indices into buf. Returns
        the samples dropped."""
        drop = len(self.buf) - int(self.backlog_target * RATE)
        if len(self.buf) <= int(self.max_backlog * RATE) or drop <= 0:
            return 0
        self.buf = self.buf[drop:].copy()
        self.offset += drop
        if self.last_speech_end is not None:
            self.last_speech_end = self.last_speech_end - drop if self.last_speech_end > drop else None
        self.pauses = [at - drop for at in self.pauses if at > drop]
        self.samples_at_last_pass = 0
        self.speech_end_at_last_pass = None
        self.skipped_samples += drop
        log.warning("the computer is slower than real time: skipped %.0f s of the oldest audio to catch up with the "
                    "present (%.0f s skipped in this session so far)", drop / RATE, self.skipped_samples / RATE)
        return drop

    async def end_skipped_line(self, dropped):
        """Tells the phone what `skip_backlog` dropped, and ends the line on
        its screen: carried on under the same number, its words were
        replaced with words from two minutes later. In that order, so a
        phone can mark the line as cut before its final settles it."""
        unread = self.offset - dropped + min(self.live_read, dropped)
        speech = sum(max(0, min(end, self.offset) - max(end - DETECTOR_BLOCK, unread))
                     for end in self.speech_blocks)
        self.speech_blocks = [end for end in self.speech_blocks if end > self.offset]
        await self.ws.send(json.dumps({"type": "skipped", "seconds": round(speech / RATE),
                                       "end_s": round(self.offset / RATE, 3)}))
        if self.live_frame is not None:
            self.remember(self.live_frame["text"])
            await self.ws.send(json.dumps({**self.live_frame, "final": True}, ensure_ascii=False))
            self.utterance += 1
            self.live_frame = None
        self.live_read = 0

    async def tell_if_behind(self):
        """Counts from the last pass, and only speech: a long line someone is
        still saying is read again and again, and is not late."""
        read = self.samples_at_last_pass
        speaking = self.last_speech_end is not None and self.last_speech_end > read
        waiting = (len(self.buf) - read) / RATE if speaking else 0.0
        if waiting >= self.behind_from or (self.behind_told and waiting >= self.behind_until):
            if self.behind_told and abs(waiting - self.behind_told) < self.behind_step:
                return
            self.behind_told = round(waiting)
        elif self.behind_told:
            self.behind_told = 0
        else:
            return
        await self.ws.send(json.dumps({"type": "behind", "seconds": self.behind_told}))

    def names(self):
        return front_terms(self.vocabulary, self.t.count_tokens, NAMES_TOKENS) if self.vocabulary else []

    def hotwords(self):
        return ", ".join(self.names()) or None

    def remember(self, text):
        if text:
            self.previous_text = (self.previous_text + " " + text).strip()[-400:]

    def prompt(self):
        parts = []
        if self.vocabulary:
            parts.append(", ".join(self.names()) + ".")
        if self.t.context and self.previous_text:
            parts.append(self.previous_text[-200:])
        return " ".join(parts) or None

    def detected_through(self, line_end):
        # A later sentence can arrive even while Silero checks this one.
        at = self.offset + line_end
        if self.detector_speech_end <= at:
            return self.detector_speech_end - self.offset
        through = bisect.bisect_right(self.speech_blocks, at)
        return self.speech_blocks[through - 1] - self.offset if through else line_end

    def quiet_at_cap(self, line_end, cap):
        if line_end + DETECTOR_BLOCK <= cap:
            return True
        if line_end >= cap or self.detector_speech_end != self.offset + line_end:
            return False
        # The last partial block has not reached the detector. Check its
        # level without feeding it twice or treating ongoing speech as quiet.
        level = float(np.sqrt(np.mean(np.square(self.buf[line_end:cap]))))
        return self.detector.digital_silence <= level <= self.detector.threshold()

    async def quiet_voice_end(self, line_end):
        """Where the voice going at `line_end` stops, by Silero.

        The energy detector loses soft words (the end of a sentence after a
        comma, in FLEURS he-34 and he-32), and audio after its last speech
        was never transcribed. Silero still hears them; a silence of `pause`
        by its measure ends the voice here too. That silence is counted from
        where Silero last heard the voice, not from `line_end`, which the
        detector rounds to the end of a reading: counted from there, a pause
        a little over `pause` measured under it and two sentences ran into
        one line. It reads only the audio the answer can depend on, off the
        event loop, which goes on taking audio meanwhile."""
        most = self.detected_through(line_end) + int(self.quiet_voice_most * RATE)
        start = max(0, line_end - int(self.quiet_lead * RATE))
        stamps = await asyncio.get_running_loop().run_in_executor(
            VOICE_THREAD, speech_stamps, self.buf[start:most].copy())
        cut = line_end - start
        begun = [stamp for stamp in stamps if stamp["start"] < cut]
        heard = begun[-1]["end"] if begun else cut
        for stamp in stamps[len(begun):]:
            if stamp["start"] - heard >= int(self.pause * RATE):
                break
            heard = stamp["end"]
        return min(start + max(cut, heard), most)

    async def run(self):
        R = RATE
        pause, pad, keep = int(self.pause * R), int(self.trailing_pad * R), int(self.leading_keep * R)
        max_s = int(self.max_utterance * R)
        while True:
            # Cleared before looking, so audio that lands between the look
            # and the wait still wakes it.
            self.changed.clear()
            skipped = self.skip_backlog()
            if skipped:
                await self.end_skipped_line(skipped)
            await self.tell_if_behind()
            total = len(self.buf)
            end_speech = self.last_speech_end
            if end_speech is None:
                if total > keep:
                    self.buf = self.buf[total - keep:]
                    self.offset += total - keep
                if self.finished:
                    return
                await self._wait()
                continue
            # A pass slower than the pause (a busy or small card) used to
            # find the next sentence already started, and ran the two
            # together into one line until the length limit cut it,
            # sometimes inside a word.
            line_end = self.pauses[0] if self.pauses else end_speech
            pause_reached = bool(self.pauses) or total - end_speech >= pause
            too_long = total >= max_s
            final = pause_reached or too_long or self.finished
            if line_end <= max_s and (pause_reached or self.finished
                                      or (too_long and self.quiet_at_cap(line_end, max_s))):
                voice_end = await self.quiet_voice_end(line_end)
                if voice_end > line_end:
                    self.last_speech_end = max(self.last_speech_end, voice_end)
                    later = [at for at in self.pauses if at > voice_end]
                    # A pause a slow pass left waiting still ends the line,
                    # unless the voice is going on past it.
                    if self.pauses and len(self.buf) - voice_end >= pause:
                        later.insert(0, voice_end)
                    self.pauses = later
                    continue
            # Once the voice stops, another live pass reads the same words
            # plus silence and changes nothing on screen, but it holds the
            # GPU when the pause ends, so the finished pass had to wait for
            # it. Live passes run only when there is speech they haven't read.
            if not final and (total - self.samples_at_last_pass < int(self.live_interval * R)
                              or end_speech == self.speech_end_at_last_pass):
                await self._wait()
                continue
            if not final:
                window = self.buf[:total]
            else:
                end = min(total, line_end + pad)
                # A slow pass can leave more than the longest line waiting,
                # even past a pause or the end: cut near the limit, not near
                # the end of that backlog, or Whisper gets more than its
                # 30 s window. The rest is the next line.
                cut_for_length = (too_long and not pause_reached and not self.finished) or end > max_s
                if cut_for_length:
                    end = min(end, max_s)
                window = self.buf[:end]
                # When the quiet word fits, a cut at the quietest point
                # can split the word itself and leave a sliver on its own.
                soft_end_fits = line_end <= max_s and self.detected_through(line_end) < line_end
                if cut_for_length and not soft_end_fits:
                    cut = quietest_point(window, len(window), int(self.cut_look_back * R), int(self.cut_frame * R))
                    window = window[:cut]
            self.samples_at_last_pass = total
            self.speech_end_at_last_pass = end_speech
            if final and pause_reached:
                self.final_lag_seconds.append(max(0, total - line_end - pause) / R)
            started = time.monotonic()
            text, confidence, pieces = await self.t.transcribe(
                window.copy(), self.language, self.prompt(), final, self.hotwords(),
                beam=self.beam)
            if final:
                # Only lines with words: a line the voice gate skipped
                # comes back at once without the model, and in a noisy
                # room those made a slow card's median read 0.00 s.
                if text:
                    self.lines += 1
                    self.final_seconds.append(time.monotonic() - started)
                elif pieces:
                    # Words dropped here still go to the phone, which shows
                    # a sentence said twice once: not an empty line.
                    self.left_to_phone += 1
                else:
                    self.empty_finals += 1
            # A pass this server dropped is still sent when the model wrote
            # something: the phone filters the segments itself, and keeps a
            # sentence said twice that the compression check here drops.
            if text or pieces or final:
                frame = {
                    "type": "text", "utterance": self.utterance, "text": text,
                    "final": final, "confidence": confidence, "segments": pieces,
                    "end_s": round((self.offset + len(window)) / R, 3)}
                await self.ws.send(json.dumps(frame, ensure_ascii=False))
                self.live_frame = None if final else frame
            self.live_read = 0 if final else len(window)
            if final:
                self.remember(text)
                used = len(window)
                self.buf = self.buf[used:]
                self.offset += used
                self.speech_blocks = [end for end in self.speech_blocks if end > self.offset]
                if self.last_speech_end is not None:
                    self.last_speech_end = self.last_speech_end - used if self.last_speech_end > used else None
                self.pauses = [at - used for at in self.pauses if at > used]
                self.utterance += 1
                self.samples_at_last_pass = 0
                self.speech_end_at_last_pass = None
                # Let the next look report that we caught up, even after
                # the last pass of a finished session.

    def summary(self):
        minutes = (self.offset + len(self.buf)) / RATE / 60
        empty = f"{self.empty_finals} finished empty"
        if self.left_to_phone:
            empty += f", {self.left_to_phone} left to the phone's filter"
        if self.skipped_samples:
            empty += f", {self.skipped_samples / RATE:.0f} s skipped to catch up"
        if not self.final_seconds:
            return f"{minutes:.1f} min of audio, no lines, {empty}"
        median = sorted(self.final_seconds)[len(self.final_seconds) // 2]
        lag = sorted(self.final_lag_seconds)[len(self.final_lag_seconds) // 2] if self.final_lag_seconds else 0.0
        return (f"{minutes:.1f} min of audio, {self.lines} lines, {empty}, "
                f"finished-line pass median {median:.2f} s, worst {max(self.final_seconds):.2f} s, "
                f"wait after the pause median {lag:.2f} s")

    async def _wait(self):
        try:
            await asyncio.wait_for(self.changed.wait(), timeout=0.05)
        except asyncio.TimeoutError:
            pass


REPORTS_DIR = os.path.join(os.path.dirname(os.path.abspath(__file__)), "reports")
MAX_REPORT_CHARS = 1_000_000


def report_order(name):
    """Oldest first. By name alone, a second report in the same second
    ("...-2.txt") came before the first ("....txt"), and "-10" before "-2",
    so trimming to 50 threw away newer reports and kept older ones."""
    parts = name[:-len(".txt")].split("-")
    count = parts[2] if len(parts) > 2 else "1"
    return parts[:2], int(count) if count.isdigit() else 0


LOG_MAX_BYTES = 5_000_000
LOG_BACKUPS = 2


class OwnerOnlyRotatingFileHandler(logging.handlers.RotatingFileHandler):
    """The log names who connected and when: on a shared Linux machine a
    file made at rollover would get the default permissions. Windows keeps
    the install folder's access list."""

    def _open(self):
        stream = super()._open()
        if os.name != "nt":
            with contextlib.suppress(OSError):
                os.chmod(self.baseFilename, 0o600)
        return stream


failed_loads = set()
MODELS_UNAVAILABLE = ("The speech models could not be loaded, so phones use their own model. The graphics card may be "
                      "out of memory or its driver too old. Ozen tries again when the next phone connects.")


def note_problem(text, kind):
    if problem_dir:
        link_status.record_problem(problem_dir, text, kind)


def problem_gone(*kinds):
    if problem_dir:
        # A phone can pair successfully while a speech model is still unavailable.
        fallback = (MODELS_UNAVAILABLE, "models") if failed_loads else None
        link_status.clear_problem(problem_dir, *kinds, fallback=fallback)


class ProblemNote(logging.Handler):
    def emit(self, record):
        try:
            notice = getattr(record, "pairing_notice", None)
            note_problem(notice or f"Ozen hit a serious problem. {record.getMessage()[:200]}", "critical")
        except Exception:
            pass


def watch_problems(folder):
    global problem_dir
    problem_dir = folder
    failed_loads.clear()
    for old in [h for h in log.handlers if isinstance(h, ProblemNote)]:
        log.removeHandler(old)
    handler = ProblemNote(logging.CRITICAL)
    log.addHandler(handler)


def port_is_taken(error):
    return link_status.port_taken(error)


def port_taken_exit(port, folder):
    sentence = link_status.port_sentence(port)
    log.error("%s Trying again in %d seconds.", sentence, LOAD_RETRY_SECONDS)
    link_status.record_problem(folder, sentence, "port")
    stop = SystemExit(sentence)
    stop.code = PORT_TAKEN_EXIT
    return stop


async def serve_and_wait_if_port_taken(args, *rest):
    try:
        await serve(args, *rest)
    except SystemExit as stop:
        if stop.code == PORT_TAKEN_EXIT:
            logging.shutdown()
            time.sleep(LOAD_RETRY_SECONDS)
        raise


def setup_logging(log_file="", max_bytes=LOG_MAX_BYTES, backups=LOG_BACKUPS):
    if log_file:
        handler = OwnerOnlyRotatingFileHandler(log_file, maxBytes=max_bytes, backupCount=backups,
                                                       encoding="utf-8", delay=True)
        handler.setFormatter(logging.Formatter("%(asctime)s %(message)s"))
        logging.basicConfig(level=logging.INFO, handlers=[handler], force=True)
    else:
        logging.basicConfig(level=logging.INFO, format="%(asctime)s %(message)s")
    # faster-whisper logs every pass ("Processing audio with duration ..."),
    # several a second while captions run: 94% of the lines in a night's
    # log.
    # Its warnings still show.
    logging.getLogger("faster_whisper").setLevel(logging.WARNING)


def save_report(text, client):
    """A diagnostics report the phone sent (Settings, Diagnostics), kept
    next to the server for whoever looks after the phone. Older ones stay;
    only the newest 50 are kept."""
    # Reports hold the conversation's lines: on a shared Linux machine the
    # default permissions let every other account read them.
    # A folder these permissions can't be set on (another account's) keeps
    # its old ones: the report must still be saved.
    os.makedirs(REPORTS_DIR, mode=0o700, exist_ok=True)
    with contextlib.suppress(OSError):
        os.chmod(REPORTS_DIR, 0o700)
    stamp = time.strftime("%Y%m%d-%H%M%S")
    name, n = stamp + ".txt", 1
    while os.path.exists(os.path.join(REPORTS_DIR, name)):
        n += 1
        name = f"{stamp}-{n}.txt"
    # JSON can carry half of a character pair, which UTF-8 can't store: it
    # failed the write with the file already open, leaving just the header
    # and ending the session. It is kept as a "?" instead.
    report = f"from: {client or 'unknown app'}\n\n{text[:MAX_REPORT_CHARS]}"
    report = report.encode("utf-8", "replace").decode("utf-8")
    path = os.path.join(REPORTS_DIR, name)
    try:
        with open(path, "w", encoding="utf-8", opener=lambda path, flags: os.open(path, flags, 0o600)) as f:
            f.write(report)
    except OSError:
        # A full disk fails the write with the file already made: an
        # empty report left behind would push a real one out of the 50.
        with contextlib.suppress(OSError):
            os.remove(path)
        raise
    # The new report is saved by now: an old one that can't be removed (held
    # open on Windows, say) is no reason to tell the phone it wasn't.
    with contextlib.suppress(OSError):
        reports = sorted((n for n in os.listdir(REPORTS_DIR) if n.endswith(".txt")), key=report_order)
        for old in reports[:-50]:
            with contextlib.suppress(OSError):
                os.remove(os.path.join(REPORTS_DIR, old))
    return name


def requested_beam(value):
    """The phone's beam if it sent a sensible one, else None (the server's
    --beam). A bool is an int to Python and is refused like any other junk."""
    if isinstance(value, bool) or not isinstance(value, int):
        return None
    return value if 1 <= value <= 10 else None


# A program may keep only 256 (a Mac) or 1,024 (many Linux services) files
# and connections open unless it asks for more, so a burst of connections (a
# flood from the internet: a Funnel address is public) could leave no room
# for a phone. Asking costs nothing; Windows has no such limit for sockets.
OPEN_FILES_WANTED = 65_536
OPEN_FILES_MAC_MOST = 10_240


def raise_open_file_limit():
    if resource is None:
        return
    soft, hard = resource.getrlimit(resource.RLIMIT_NOFILE)
    if soft == resource.RLIM_INFINITY:
        return
    most = OPEN_FILES_WANTED if hard == resource.RLIM_INFINITY else min(hard, OPEN_FILES_WANTED)
    for wanted in (most, min(most, OPEN_FILES_MAC_MOST)):
        if wanted <= soft:
            return
        try:
            resource.setrlimit(resource.RLIMIT_NOFILE, (wanted, hard))
            return
        except (ValueError, OSError):
            continue
    log.info("could not raise the open-file limit above %d", soft)


# A refused peer gets this long to answer the goodbye instead of the usual
# 10 s. A flood that never answers would otherwise keep each socket that
# long after the refusal, outside the count of connections waiting to say
# hello; a phone answers in well under a second.
REFUSED_GOODBYE_WAIT = 1


async def refuse(ws, code, detail):
    """A peer that already hung up (a port scan, a check that gave up)
    gets no reply; sending anyway raised and put a traceback in the log."""
    ws.close_timeout = REFUSED_GOODBYE_WAIT
    try:
        await ws.send(json.dumps({"type": "error", "code": code, "detail": detail}))
    except websockets.ConnectionClosed:
        pass


async def close_failed(ws, code):
    """Says why before closing with 1011, so the phone does not take a
    computer that answered for one that cannot be reached."""
    with contextlib.suppress(websockets.ConnectionClosed):
        await ws.send(json.dumps({"type": "error", "code": code, "detail": ""}))
    await ws.close(code=1011, reason="transcription failed")


def ready_frame(model):
    return json.dumps({"type": "ready", "model": model, "version": PROTOCOL_VERSION, "server": SERVER_RELEASE})


async def say_still_loading(ws, models, longest):
    """A first start or download of the models can outlast the 35 s of
    speech a phone waits for an answer, and then the phone gave up on the
    computer. Both phones take any frame they read as a sign of life and
    ignore a second "ready", so one goes out now and then until the models
    are in memory. Only for `longest` seconds: a computer that has kept a
    phone waiting longer than it can hold speech drops the oldest, so the
    phone is left to give up and caption by itself."""
    until = time.monotonic() + longest
    while True:
        await asyncio.sleep(STILL_LOADING_EVERY)
        if not models.still_loading or time.monotonic() > until:
            return
        await ws.send(ready_frame(models.name))


def worker_failed(error):
    """A phone that hangs up while a line is on its way ends the worker
    with ConnectionClosed; that is a goodbye, not a failed session."""
    return error is not None and not isinstance(error, websockets.ConnectionClosed)


# Each connection may take 10 s to say hello, and a Funnel address is
# public, so a flood of silent connections could otherwise hold every socket
# the computer allows. Past this many, the one that has waited longest is let
# go. A phone says hello a moment after connecting, so this reaches a phone
# only if a thousand connections arrive within that moment; turning the
# newest away instead (#327) let a few dozen silent ones keep phones out.
MAX_WAITING_HELLOS = 1024
waiting_hellos = {}
let_go_logged_at = None


async def read_hello(ws, peer):
    global let_go_logged_at
    if len(waiting_hellos) >= MAX_WAITING_HELLOS:
        oldest = next(iter(waiting_hellos))
        del waiting_hellos[oldest]
        oldest.cancel()
        if let_go_logged_at is None or time.monotonic() - let_go_logged_at > 60:
            let_go_logged_at = time.monotonic()
            log.warning("%d connections are waiting to say hello; letting the oldest go (latest from %s)",
                        MAX_WAITING_HELLOS, peer)
    reading = asyncio.ensure_future(ws.recv())
    waiting_hellos[reading] = None
    try:
        await asyncio.wait({reading}, timeout=10)
    finally:
        waiting_hellos.pop(reading, None)
        reading.cancel()
    if not reading.done() or reading.cancelled() or reading.exception() is not None:
        return None
    try:
        return json.loads(reading.result())
    except Exception:
        return None


# A wrong code is answered one a second at most, however many arrive at once:
# a Funnel is public and every connection through it comes from this computer,
# so a block per address would lock the family out. Past this many waiting,
# a wrong code is dropped with no reply and no log line. The right code is
# never held back: a phone told "unauthorized" asks to be paired again. So
# this keeps the log small; what stops guessing is the code's 96 bits.
WRONG_CODE_DELAY = 1.0
MAX_QUEUED_WRONG_CODES = 32
wrong_code_slot = 0.0

# Several phones of a family at most; a paired phone that opens more would
# keep the graphics card busy for everyone.
MAX_SESSIONS = 16
open_sessions = 0
BUSY_LOG_EVERY = 60
busy_logged_at = None
busy_refused = 0


def note_busy(peer):
    global busy_logged_at, busy_refused
    busy_refused += 1
    now = time.monotonic()
    if busy_logged_at is not None and now - busy_logged_at < BUSY_LOG_EVERY:
        return
    log.warning("refused %s: %d sessions are open (%d refused since the last line)", peer, open_sessions, busy_refused)
    busy_logged_at, busy_refused = now, 0


def wrong_code_queue_full():
    return wrong_code_slot - time.monotonic() > WRONG_CODE_DELAY * MAX_QUEUED_WRONG_CODES


async def wait_for_wrong_code_turn():
    global wrong_code_slot
    now = time.monotonic()
    slot = max(now, wrong_code_slot)
    wrong_code_slot = slot + WRONG_CODE_DELAY
    await asyncio.sleep(slot - now)


async def handle(ws, transcriber, token, live_interval, make_enhancer=None, general=None, calls=None):
    global open_sessions
    peer = ws.remote_address
    hello = await read_hello(ws, peer)
    if not isinstance(hello, dict):
        await refuse(ws, "bad_request", "hello expected")
        return
    # JSON can carry half of a character pair ("\ud800") that no text
    # encoding accepts; surrogatepass turns it into bytes no code matches,
    # so it is refused like any wrong code instead of crashing the handler.
    guess = str(hello.get("token", "")).encode(errors="surrogatepass")
    if hello.get("type") != "hello" or not hmac.compare_digest(guess, token.encode()):
        if wrong_code_queue_full():
            return
        await wait_for_wrong_code_turn()
        log.warning("wrong pairing code from %s", peer)
        note_problem("A phone was turned away because it sent the wrong pairing code. "
                     "Pair it again with the code on this page.", "phone")
        await refuse(ws, "unauthorized", "")
        return
    if calls is not None and hello.get("purpose") == "calls":
        problem_gone("phone")
        await calls.phone(ws, hello)
        return
    beam = requested_beam(hello.get("beam"))
    language = whisper_language(hello.get("language", "he"))
    if language is None:
        # One unknown code would fail every pass of the session, and passes
        # that fail in a row restart the whole server for every phone.
        log.warning("refused %s: language %.20r", peer, hello.get("language"))
        note_problem("A phone was turned away because it asked for a language this computer doesn't know.", "phone")
        await refuse(ws, "unsupported_language", "")
        return
    problem_gone("phone")
    if open_sessions >= MAX_SESSIONS:
        note_busy(peer)
        await refuse(ws, "busy", "")
        return
    if general is not None and not speaks_hebrew(language):
        transcriber = general
    on_demand = isinstance(transcriber, OnDemandTranscriber)
    if on_demand:
        transcriber.opened()
    worker = None
    waiting = None
    session = None
    purpose = str(hello.get("purpose", "captions"))[:20]
    open_sessions += 1
    try:
        # A check or a report sends no sound: loading for one would take
        # the graphics card for a phone that only asked whether the
        # computer is there. Sound that does come still loads the models.
        if on_demand and purpose == "captions":
            transcriber.prepare()
        vocabulary = hello.get("vocabulary")
        session = Session(ws, transcriber, language,
                          clean_vocabulary(vocabulary),
                          live_interval, make_enhancer() if make_enhancer and purpose == "captions" else None, beam)
        await ws.send(ready_frame(transcriber.name))
        client = str(hello.get("client", ""))[:80]
        log.info("session from %s: %s, %s, beam %s", peer, purpose, client or "unknown app", beam or transcriber.beam)
        worker = asyncio.create_task(session.run())
        if on_demand and purpose == "captions":
            waiting = asyncio.create_task(say_still_loading(ws, transcriber,
                                                            session.max_backlog - PHONE_GIVES_UP_AFTER))
            waiting.add_done_callback(lambda task: task.cancelled() or task.exception())

        # A pass that fails (a CUDA error, say) must end the connection: an
        # open socket that never sends text again would keep the phone waiting
        # instead of switching to its own model.
        def worker_done(task):
            if not task.cancelled() and worker_failed(task.exception()):
                log.error("session from %s failed: %r", peer, task.exception())
                loading = getattr(task.exception(), "models_unavailable", False)
                code = "models_unavailable" if loading else "transcription_failed"
                asyncio.ensure_future(close_failed(ws, code))

        worker.add_done_callback(worker_done)
        async for message in ws:
            if isinstance(message, bytes):
                if session.enhancer is None:
                    session.add_audio(message)
                else:
                    session.add_chunk(await asyncio.to_thread(session.clean, message))
                continue
            try:
                msg = json.loads(message)
            except ValueError:
                continue
            if not isinstance(msg, dict):
                continue
            if msg.get("type") == "vocabulary":
                terms = msg.get("terms")
                session.vocabulary = clean_vocabulary(terms)
            elif msg.get("type") == "report":
                try:
                    name = save_report(str(msg.get("text", "")), client)
                except OSError as error:
                    # Raised, it ended the session with no answer at all.
                    log.error("could not save the report from %s (%s)", peer, error)
                    await ws.send(json.dumps({"type": "error", "code": "report_not_saved", "detail": ""}))
                    continue
                log.info("report from %s saved as %s", peer, name)
                await ws.send(json.dumps({"type": "report_saved", "name": name}))
            elif msg.get("type") == "end":
                session.finished = True
                session.changed.set()
                break
        # A phone that only checked whether the server is there hangs up
        # without "end"; its worker would otherwise wait for audio forever.
        if session.finished:
            await worker
    except websockets.ConnectionClosed:
        pass
    except Exception as error:
        log.error("session from %s ended with %r", peer, error)
    finally:
        open_sessions -= 1
        if worker is not None:
            worker.cancel()
        if waiting is not None:
            waiting.cancel()
        if on_demand:
            transcriber.closed()
        if session is not None:
            log.info("session from %s ended: %s", peer, session.summary())


def parse_args(argv):
    p = argparse.ArgumentParser()
    p.add_argument("--host", default="0.0.0.0")
    p.add_argument("--port", type=int, default=8765)
    p.add_argument("--tls-port", type=int, default=8766,
                   help="also serve over TLS (the encrypted home link) on this port; 0 turns it off")
    p.add_argument("--cert-dir", default=os.path.dirname(os.path.abspath(__file__)),
                   help="where lan-cert.pem and lan-key.pem for --tls-port are kept")
    p.add_argument("--model", default="ivrit-ai/whisper-large-v3-turbo-ct2")
    p.add_argument("--device", default="cuda")
    p.add_argument("--compute-type", default="float16")
    # Finished lines only; live passes stay greedy. Measured on the 2080 Ti
    # with large-v3 for finished lines: conversation WER 8.9 -> 8.3%,
    # lectures 12.8 -> 12.7%, about 0.15 s more per finished line.
    p.add_argument("--beam", type=int, default=5)
    p.add_argument("--final-model", default="",
                   help="a stronger model for finished lines only, e.g. ivrit-ai/whisper-large-v3-ct2")
    p.add_argument("--context", action="store_true")
    p.add_argument("--speech-gate", type=float, default=0.05,
                   help="skip a line when less than this share of it is a voice; 0 turns it off")
    p.add_argument("--live-interval", type=float, default=0.3)
    p.add_argument("--enhance-mix", type=float, default=0.0,
                   help="mix this share of GTCRN-cleaned audio with the original (see enhance.py); 0 turns it off")
    p.add_argument("--enhance-model", default=os.path.join(os.path.dirname(os.path.abspath(__file__)), "gtcrn_simple.onnx"))
    p.add_argument("--general-model", default="large-v3-turbo",
                   help="for phones whose people speak another language than Hebrew, loaded when such a phone "
                        "connects; empty turns it off and every language gets --model")
    p.add_argument("--unload-after", type=float, default=0.0,
                   help="load the models only when a phone connects, and free the graphics card after this many "
                        "minutes with no phone connected; 0 loads them at startup and keeps them")
    p.add_argument("--log-file", default="",
                   help="write the log to this file, rolled over at 5 MB with 2 older files kept; "
                        "empty logs to the console (the systemd service's journal)")
    p.add_argument("--no-calls", action="store_true",
                   help="turn off calls (calls.py): no call page and no line for phones that ask for one")
    if "@options.txt" in argv:
        i = argv.index("@options.txt")
        try:
            with open("options.txt", encoding="utf-8-sig") as options:
                lexer = shlex.shlex(options, posix=True)
                lexer.whitespace_split = True
                lexer.commenters = ""
                lexer.escape = ""
                argv = argv[:i] + list(lexer) + argv[i + 1:]
        except (OSError, ValueError) as error:
            p.error(f"options.txt: {error}")
    return p.parse_args(argv)


async def main():
    args = parse_args(sys.argv[1:])
    token = pairing_code(os.environ.get("OZEN_TOKEN", ""))
    if not token:
        raise SystemExit("set OZEN_TOKEN to the pairing code the phone will send")
    setup_logging(args.log_file) if args.log_file else setup_logging()
    watch_problems(args.cert_dir)
    raise_open_file_limit()
    general = OnDemandTranscriber(lambda: load_general(args), args.general_model, args.beam,
                                  (args.unload_after or GENERAL_IDLE_MINUTES) * 60, args.context) if args.general_model else None
    if args.unload_after > 0:
        models = OnDemandTranscriber(lambda: load_models(args), args.model if not args.final_model else
                                     f"{args.model} + {args.final_model}", args.beam, args.unload_after * 60, args.context)
        await serve_and_wait_if_port_taken(args, models, token, audio_cleaner(args), general)
        return

    async def load(compute_type):
        transcriber = Transcriber(args.model, args.device, compute_type, args.beam, args.context, args.final_model or None,
                                  args.speech_gate)
        # Warm the models so the first sentence isn't slow. Past the voice
        # gate: silence would stop there and never reach the GPU. A broken
        # CUDA library often shows only here, on the first pass; outside
        # the try below it ended the server with 1, which run.sh never restarts.
        await transcriber.transcribe(np.zeros(RATE, dtype=np.float32), "he", None, False, gate=False)
        # No live-model stand-in here: a finished-line model the card has no
        # room for must fail the load, so a smaller compute type is tried.
        await transcriber.transcribe(np.zeros(RATE, dtype=np.float32), "he", None, True, gate=False, fall_back=False)
        return transcriber

    started = time.monotonic()
    try:
        transcriber = await load_fitting_async(load, args.device, args.compute_type)
    except Exception as error:
        # run.cmd starts the server again at once: without the wait a card
        # that can't take the models would fill the log every few seconds,
        # and the log would never say why the phone finds nothing.
        log.critical("could not load or run the speech models on the graphics card (%s). Another program may be using its "
                     "memory, or the card or its driver may be too old. Trying again in %d seconds.", error, LOAD_RETRY_SECONDS)
        note_problem("The speech models could not be loaded, so phones get no captions. The graphics card may be out of "
                     f"memory or its driver too old. Ozen tries again in {LOAD_RETRY_SECONDS} seconds.", "models")
        logging.shutdown()
        time.sleep(LOAD_RETRY_SECONDS)
        raise SystemExit(4)
    log.info("models loaded and warmed in %.1f s", time.monotonic() - started)
    problem_gone("models", "critical")
    await serve_and_wait_if_port_taken(args, transcriber, token, audio_cleaner(args), general)


def audio_cleaner(args):
    if args.enhance_mix <= 0:
        return None
    from enhance import StreamingEnhancer
    make_enhancer = lambda: StreamingEnhancer(args.enhance_model, args.enhance_mix)
    make_enhancer()
    log.info("cleaning audio: %.0f%% GTCRN", args.enhance_mix * 100)
    return make_enhancer


def tls_context(folder):
    import lan_tls
    return lan_tls.server_context(folder)


# The library reads everything that has arrived before anything else gets a
# turn, and a frame with nothing in it costs as much as a full one: a quarter
# of a megabyte of empty pings held up everyone's captions for two seconds.
# A phone sends a few such frames a minute, and its sound comes in far larger
# ones.
SMALL_FRAME = 128
MOST_SMALL_FRAMES = 200
SMALL_FRAMES_SECONDS = 10


def frame_limit():
    """Options for the library that end a connection which sends a flood of
    pings or of tiny frames, counted before the first of them is answered."""
    try:
        if int(websockets.__version__.split(".")[0]) < 14:
            return {}
        from websockets.asyncio.server import ServerConnection
        from websockets.exceptions import ProtocolError
    except (ImportError, AttributeError):
        return {}

    class Connection(ServerConnection):
        def __init__(self, protocol, *args, **kwargs):
            super().__init__(protocol, *args, **kwargs)
            read, small, since = protocol.recv_frame, 0, time.monotonic()

            def recv_frame(frame):
                nonlocal small, since
                if len(frame.data) < SMALL_FRAME:
                    small += 1
                    if small > MOST_SMALL_FRAMES:
                        now = time.monotonic()
                        if now - since < SMALL_FRAMES_SECONDS:
                            self.transport.abort()
                            raise ProtocolError("too many small frames")
                        small, since = 1, now
                read(frame)

            protocol.recv_frame = recv_frame

    return {"create_connection": Connection}


def open_calls(args):
    """Calls are apart from captions: whatever stops them turns off only
    them."""
    if getattr(args, "no_calls", True):
        return None

    def note(text):
        if text:
            note_problem(text, "calls")
        else:
            problem_gone("calls")

    try:
        from calls import Calls
        calls = Calls(args.cert_dir, SERVER_RELEASE, note=note)
    except Exception as error:
        log.error("calls are off: %s", error)
        note("Calls can't reach the phone, because that part of Ozen did not start. Captions still work. Run setup again.")
        return None
    problem_gone("calls")
    return calls


GOODBYE_SECONDS = 3.0


async def track(ws, connections, handling):
    connections.add(ws)
    try:
        await handling
    finally:
        connections.discard(ws)


def stop_signals(loop, stop):
    for name in ("SIGTERM", "SIGINT"):
        try:
            loop.add_signal_handler(getattr(signal, name), stop.set)
        except (NotImplementedError, RuntimeError, AttributeError, ValueError):
            pass


async def say_goodbye(connections, listeners):
    log.info("stopping: no new connections, closing %d open ones", len(connections))
    closing = [asyncio.ensure_future(ws.close(code=1001, reason="going away")) for ws in list(connections)]
    closing.append(asyncio.ensure_future(listeners.aclose()))
    if closing:
        await asyncio.wait(closing, timeout=GOODBYE_SECONDS)


async def serve(args, transcriber, token, make_enhancer, general=None):
    connections = set()
    stop = asyncio.Event()
    stop_signals(asyncio.get_running_loop(), stop)
    calls = open_calls(args)
    options = {**frame_limit(), **({"process_request": calls.answer_request} if calls else {})}

    def connection(ws):
        if calls and calls.takes(ws):
            return track(ws, connections, calls.browser(ws))
        return track(ws, connections, handle(ws, transcriber, token, args.live_interval, make_enhancer, general, calls))

    async with contextlib.AsyncExitStack() as servers:
        try:
            await servers.enter_async_context(
                websockets.serve(connection, args.host, args.port, max_size=2**22, ping_interval=10, ping_timeout=20,
                                 **options))
        except OSError as error:
            if port_is_taken(error):
                raise port_taken_exit(args.port, args.cert_dir) from None
            raise
        problem_gone("port")
        if isinstance(transcriber, OnDemandTranscriber):
            log.info("listening on %s:%d with %s, loaded when a phone connects and freed after %.0f idle minutes",
                     args.host, args.port, transcriber.name, transcriber.unload_after / 60)
        else:
            log.info("listening on %s:%d with %s", args.host, args.port, transcriber.name)
        await listen_encrypted(args, connection, servers, options)
        if general is not None:
            log.info("other languages than Hebrew use %s, loaded when such a phone connects and freed after %.0f idle "
                     "minutes", general.name, general.unload_after / 60)
        idle = [models for models in (transcriber, general) if isinstance(models, OnDemandTranscriber)]
        work = asyncio.ensure_future(asyncio.gather(*(unload_when_idle(models) for models in idle)) if idle
                                     else asyncio.Future())
        home = None
        if calls:
            try:
                from home_calls import HomeCalls
                home = HomeCalls(calls)
                home.start()
            except Exception:
                log.warning("Phone calls could not start. Check the private call settings.")
        stopper = asyncio.ensure_future(stop.wait())
        try:
            await asyncio.wait({work, stopper}, return_when=asyncio.FIRST_COMPLETED)
            if not stopper.done():
                work.result()
                return
        finally:
            work.cancel()
            stopper.cancel()
            if home:
                try:
                    await asyncio.wait_for(home.close(), GOODBYE_SECONDS)
                except Exception:
                    log.warning("Could not close the phone line cleanly.")
        await say_goodbye(connections, servers.pop_all())
        logging.shutdown()
        os._exit(0)


async def listen_encrypted(args, connection, servers, options=None):
    if not args.tls_port:
        link_status.clear(args.cert_dir)
        return
    try:
        context = tls_context(args.cert_dir)
        await servers.enter_async_context(
            websockets.serve(connection, args.host, args.tls_port, ssl=context, max_size=2**22, ping_interval=10,
                             ping_timeout=20, **(options or {})))
    except Exception as error:
        # Whatever stops the encrypted port (a missing library, a port taken,
        # certificate files that can't be read) must not stop the plain one.
        message = link_status.record(args.cert_dir, error, args.tls_port)
        log.error("%s The plain port still works.", message)
        return
    link_status.clear(args.cert_dir)
    log.info("listening on %s:%d over TLS (the encrypted home link)", args.host, args.tls_port)


if __name__ == "__main__":
    asyncio.run(main())
