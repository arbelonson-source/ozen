import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

checker = Path(__file__).with_name("count-tests.py").resolve()
app = "com.arbelonson.ozen"
startup = f"{app}.StartupWaitDeviceTest#aLaunchInFrenchWithAHomeComputerNeverHoldsTheMainThreadForALongRead"
loader = f"{app}.whisper.ModelFileLoaderDeviceTest#aModelWhoseLoadingIsStoppedDoesNotStayInMemory"
speech = f"{app}.whisper.WhisperCppDeviceTest#hebrewSpeechComesBackAsTheWordsThatWereSaid"
cpu = f"{app}.whisper.WhisperCppDeviceTest#theProcessorsOwnBuildOfTheSpeechModelCodeLoads"


class Required(unittest.TestCase):
    def result(self, results, selection="all"):
        with tempfile.TemporaryDirectory() as folder:
            log = Path(folder, "app/build/instrument.txt")
            log.parent.mkdir(parents=True)
            with log.open("w") as out:
                groups = [[r for r in results if r[0] == startup],
                          [r for r in results if ".whisper." in r[0]]]
                if selection == "all":
                    groups.append([r for r in results if not r[0].startswith(app)])
                for group in groups:
                    for name, code in group:
                        cls, method = name.split("#")
                        print(f"INSTRUMENTATION_STATUS: class={cls}\nINSTRUMENTATION_STATUS: test={method}", file=out)
                        print(f"INSTRUMENTATION_STATUS_CODE: {code}", file=out)
                    print("INSTRUMENTATION_CODE: -1", file=out)
            return subprocess.run([sys.executable, checker], cwd=folder, env=dict(os.environ, SELECTORS=selection)).returncode

    def test_missing_startup(self):
        self.assertEqual(self.result([(loader, 0), (speech, 0), (cpu, 0), ("General#passes", 0)]), 1)

    def test_skipped_loader(self):
        self.assertEqual(self.result([(startup, 0), (loader, -4), (speech, 0), (cpu, 0), ("General#passes", 0)]), 1)

    def test_ignored_speech_beside_cpu_pass(self):
        self.assertEqual(self.result([(startup, 0), (loader, 0), (speech, -3), (cpu, 0), ("General#passes", 0)]), 1)

    def test_empty_general_suite(self):
        self.assertEqual(self.result([(startup, 0), (loader, 0), (speech, 0), (cpu, 0)]), 1)

    def test_required_alone(self):
        self.assertEqual(self.result([(startup, 0), (loader, 0), (speech, 0), (cpu, 0)], "required"), 0)

    def test_optional_skip(self):
        self.assertEqual(self.result([(startup, 0), (loader, 0), (speech, 0), (cpu, 0), ("General#passes", 0), ("Other#optional", -4)]), 0)


if __name__ == "__main__":
    unittest.main()
