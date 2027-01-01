set -euo pipefail
cp -r android/app/src/main/cpp native
sed -i 's/#include <android\/log.h>/#include <cstdio>\n#include <cstring>/; /int priority =/,/__android_log_print/c\    static bool first = true;\
    if (level != GGML_LOG_LEVEL_DEBUG) fputs(message, stderr);\
    else if (first && strstr(message, "repack tensor")) { fputs(message, stderr); first = false; }
 /int result = whisper_full/i\    whisper_reset_timings(context(handle));
 /int result = whisper_full/a\    if (getenv("REPORT_TIMES")) whisper_print_timings(context(handle));
' native/whisper_jni.cpp
sed -i 's/PRIVATE whisper log/PRIVATE whisper/' native/CMakeLists.txt
cat >>native/CMakeLists.txt <<'CMAKE'
target_include_directories(ozen_whisper PRIVATE "$ENV{JAVA_HOME}/include" "$ENV{JAVA_HOME}/include/linux")
add_executable(convert ${whisper_SOURCE_DIR}/examples/quantize/quantize.cpp ${whisper_SOURCE_DIR}/examples/common-ggml.cpp)
target_include_directories(convert PRIVATE ${whisper_SOURCE_DIR}/examples)
target_link_libraries(convert PRIVATE whisper)
CMAKE
url=$(awk '/^    URL /{print $2}' native/CMakeLists.txt)
curl -fsSL --retry 4 "$url" -o source.tar.gz
echo "$(awk -F= '/URL_HASH/{print $2}' native/CMakeLists.txt)  source.tar.gz" | sha256sum -c -
mkdir upstream
tar -xf source.tar.gz --strip-components=1 -C upstream
for patch in abort reuse-encoding stale-window; do patch -d upstream -p1 <"native/whisper-$patch.patch"; done
python3 - <<'PY'
from pathlib import Path
p = Path('upstream/ggml/src/CMakeLists.txt')
s = p.read_text()
a = s.index('if (CMAKE_SYSTEM_NAME MATCHES "Linux")', s.index('elseif(GGML_SYSTEM_ARCH STREQUAL "ARM")'))
b = s.index('# Android-specific backends', a)
p.write_text(s[:a] + 'if (TRUE)\n' + s[b:])
PY
CC=clang CXX=clang++ cmake -S native -B build -DCMAKE_BUILD_TYPE=Release -DFETCHCONTENT_SOURCE_DIR_WHISPER="$PWD/upstream" \
    -DGGML_CPU_KLEIDIAI="$1" -DCMAKE_LIBRARY_OUTPUT_DIRECTORY="$PWD/lib" -DCMAKE_RUNTIME_OUTPUT_DIRECTORY="$PWD/lib"
cmake --build build -j4 >build.log || { tail -40 build.log; exit 1; }
find build -name flags.make -path '*android_arm*' -exec grep -H '^CXX_FLAGS' {} +
cp -a build/bin/*.so* lib/
ls lib
test "$(find lib -name 'libggml-cpu-android*.so' | wc -l)" = 7
