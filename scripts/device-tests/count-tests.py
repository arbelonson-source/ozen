from collections import Counter
import os
import pathlib
import re
import sys

path = pathlib.Path("app/build/instrument.txt")
text = path.read_text(errors="replace") if path.exists() else ""
results, started, current = [], [], {}
for line in text.splitlines():
    if line.startswith("INSTRUMENTATION_STATUS: class="):
        current["class"] = line.split("=", 1)[1]
    elif line.startswith("INSTRUMENTATION_STATUS: test="):
        current["test"] = line.split("=", 1)[1]
    elif line.startswith("INSTRUMENTATION_STATUS_CODE: "):
        code = int(line.split(": ", 1)[1])
        if code == 1:
            started.append((current.get("class", "?"), current.get("test", "?")))
        elif code in (0, -1, -2, -3, -4):
            results.append((current.get("class", "?"), current.get("test", "?"), code))
failed = [r for r in results if r[2] in (-1, -2)]
skipped = [r for r in results if r[2] in (-3, -4)]
print(f"Device tests: {len(results)} ran, {len(failed)} failed, {len(skipped)} skipped")
for cls, test, code in failed:
    print(f"FAILED {cls}#{test}")
for cls, test, code in skipped:
    print(f"skipped {cls}#{test}")
unfinished = Counter(started) - Counter((cls, test) for cls, test, code in results)
for cls, test in unfinished:
    print(f"unfinished {cls}#{test}")
groups = re.split(r"^INSTRUMENTATION_CODE: -1\s*$", text, flags=re.M)
finished = len(groups) > 1
ran = {(cls, test) for cls, test, code in results if code not in (-3, -4)}
if not ran:
    sys.exit("No device test completed without being skipped.")
missing = []
chosen = os.environ["SELECTORS"]
if chosen in ("all", "required"):
    app = "com.arbelonson.ozen"
    selectors = [
        f"{app}.StartupWaitDeviceTest#aLaunchInFrenchWithAHomeComputerNeverHoldsTheMainThreadForALongRead",
        f"{app}.whisper.ModelFileLoaderDeviceTest#aModelWhoseLoadingIsStoppedDoesNotStayInMemory",
        f"{app}.whisper.WhisperCppDeviceTest#hebrewSpeechComesBackAsTheWordsThatWereSaid",
        f"{app}.whisper.WhisperCppDeviceTest#theProcessorsOwnBuildOfTheSpeechModelCodeLoads",
    ]
    if any(f"{cls}#{test}" in selectors for cls, test, _ in skipped):
        sys.exit("A required device test was skipped.")
    expected = 3 if chosen == "all" else 2
    if len(groups) != expected + 1 or any(
        not re.search(r"^INSTRUMENTATION_STATUS_CODE: 0\s*$", group, re.M) for group in groups[:-1]
    ):
        sys.exit("Each device test group must finish with at least one pass.")
else:
    selectors = chosen.split(",")
for selector in selectors:
    cls, _, method = selector.partition("#")
    if selector and not any(c == cls and (not method or t == method) for c, t in ran):
        missing.append(selector)
for selector in missing:
    print(f"no test ran for {selector}")
if missing:
    sys.exit(f"{len(missing)} of the chosen tests ran none: renamed or removed?")
if unfinished or not finished or "INSTRUMENTATION_FAILED" in text or "shortMsg=" in text:
    sys.exit("The test run did not finish: the app or the runner crashed, or a test was still running at the time limit (see logcat).")
if failed:
    sys.exit(f"{len(failed)} device test(s) failed.")
