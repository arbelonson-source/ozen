import importlib.util
import tempfile
import unittest
from pathlib import Path
from unittest import mock

import numpy

HERE = Path(__file__).parent
SPEC = importlib.util.spec_from_file_location("tone_siren_prototype", HERE / "tone-siren-prototype.py")
proto = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(proto)
RATE = proto.RATE


def tone(hertz, seconds, amplitude):
    t = numpy.arange(round(seconds * RATE)) / RATE
    return amplitude * numpy.sin(2 * numpy.pi * hertz * t)


def steady(pitch, frames):
    return {"level": numpy.full(frames, -20.0), "pitch": numpy.full(frames, float(pitch)), "snr": numpy.full(frames, 40.0)}


def rising_sweeps(count, frames):
    ramp = 500.0 * 2 ** (numpy.arange(frames) / (frames - 1))
    return steady(0, count * frames) | {"pitch": numpy.tile(ramp, count)}


def write_pcm(path, sound):
    (sound * 32767).astype("<i2").tofile(path)


def median_pitch(sound):
    return float(numpy.median(proto.features(sound)["pitch"]))


class BandTests(unittest.TestCase):
    def test_low_tone_wins_over_louder_tone_above_the_band(self):
        found = median_pitch(tone(400, 1, 0.1) + tone(5000, 1, 0.3))
        self.assertAlmostEqual(found, 400, delta=20)

    def test_tone_above_4500_does_not_win(self):
        found = median_pitch(tone(1000, 1, 0.1) + tone(4800, 1, 0.3))
        self.assertAlmostEqual(found, 1000, delta=20)

    def test_tone_near_the_top_of_the_band_is_found(self):
        self.assertAlmostEqual(median_pitch(tone(4400, 1, 0.3)), 4400, delta=20)

    def test_tone_near_the_bottom_of_the_band_is_found(self):
        self.assertAlmostEqual(median_pitch(tone(380, 1, 0.3)), 380, delta=20)


class SmoothingTests(unittest.TestCase):
    def test_steady_pitch_has_no_glides(self):
        self.assertEqual(proto.glides(steady(1000, 40), 25, -35), [])

    def test_repeated_rising_sweeps_chain_to_four(self):
        self.assertEqual(proto.repeated_sweeps(rising_sweeps(4, 25), 25, -35), 4)


class CacheTests(unittest.TestCase):
    def setUp(self):
        self.folder = tempfile.TemporaryDirectory()
        self.addCleanup(self.folder.cleanup)
        self.path = Path(self.folder.name) / "clip.pcm"
        self.cache = Path(self.folder.name) / "cache"
        self.cache.mkdir()
        write_pcm(self.path, tone(1000, 2, 0.3))

    def run_cached(self, loop=0):
        with mock.patch.object(proto, "features", wraps=proto.features) as spy:
            found = proto.cached(str(self.path), str(self.cache), "clip", loop)
        return found, spy.call_count

    def test_unchanged_input_is_read_from_the_cache(self):
        self.assertEqual(self.run_cached()[1], 1)
        self.assertEqual(self.run_cached()[1], 0)

    def test_rebuilt_clip_with_the_same_name_is_measured_again(self):
        first, _ = self.run_cached()
        write_pcm(self.path, tone(2000, 2, 0.3))
        second, calls = self.run_cached()
        self.assertEqual(calls, 1)
        self.assertGreater(second["pitch"].mean(), first["pitch"].mean() * 1.5)

    def test_new_feature_version_is_measured_again(self):
        self.run_cached()
        with mock.patch.object(proto, "VERSION", "next"):
            self.assertEqual(self.run_cached()[1], 1)

    def test_version_follows_every_line_of_the_script(self):
        import hashlib
        script = (HERE / "tone-siren-prototype.py").read_bytes()
        self.assertEqual(proto.VERSION, hashlib.sha256(script).hexdigest()[:16])


class LoopTests(unittest.TestCase):
    def test_audio_is_repeated_sample_by_sample_to_the_length(self):
        sound = tone(1000, 3, 0.3)
        out = proto.looped(sound, 24)
        self.assertEqual(len(out), 24 * RATE)
        numpy.testing.assert_array_equal(out[len(sound):len(sound) + 50], sound[:50])

    def test_longer_audio_is_left_alone(self):
        sound = tone(1000, 5, 0.3)
        self.assertIs(proto.looped(sound, 4), sound)

    def test_frames_across_the_seam_are_counted(self):
        out = proto.looped(tone(1000, 3, 0.3), 24)
        self.assertEqual(len(proto.features(out)["snr"]), (24 * RATE - proto.FRAME) // proto.HOP + 1)


if __name__ == "__main__":
    unittest.main()
