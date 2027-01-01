set -euo pipefail
lscpu
grep -m1 Features /proc/cpuinfo
nproc
export LD_LIBRARY_PATH="$PWD/lib"
hf=https://huggingface.co/ggerganov/whisper.cpp/resolve/5359861c739e955e79d9a303bcbc70fb988958b1
fetch() {
    curl -fsSL --retry 4 --max-time 180 "$1" -o "$2"
    echo "$3  $2" | sha256sum -c -
}
case "$1" in
    small)
        fetch "$hf/ggml-small.bin" small.bin 1be3a9b2063867b937e64e2ec7483364a79917e157fa98c5d94b5c1fffea987b
        files=(small-q5_0 small-q8_0 small-q5_1)
        for f in small-q5_0 small-q8_0; do
            lib/convert small.bin "$f" "${f#small-}" >convert.log 2>&1 || { tail convert.log; exit 1; }
        done
        fetch "$hf/ggml-small-q5_1.bin" small-q5_1 ae85e4a935d7a567bd102fe55afc16bb595bdb618e11b2fc7591bc08120411bb
        ;;
    turbo)
        fetch "$hf/ggml-large-v3-turbo-q5_0.bin" turbo-q5_0 394221709cd5ad1f40c46e6031ca61bce88931e6e088c188294c6d5a55ffa7e2
        fetch "$hf/ggml-large-v3-turbo-q8_0.bin" turbo-q8_0 317eb69c11673c9de1e1f0d459b253999804ec71ac4c23c17ecf5fbe24e259a1
        fetch https://github.com/arbelonson-source/ozen-models/releases/download/model-ozen-turbo-hebrew-a3-ggml-q5_0-1/ggml-ozen-a3-q5_0.bin a3-q5_0 c74b66691f8f97b4a38d43b5d8ee4ec1b32b3951a99520250f36883822c910af
        files=(turbo-q5_0 turbo-q8_0 a3-q5_0)
        ;;
esac
sha256sum "${files[@]}"
wc -c "${files[@]}"
run() {
    java -Xmx512m -Djava.library.path=lib -cp 'classes:deps/*' com.arbelonson.ozen.whisper.ArmKt "$@" clips
}
if [[ $2 == wer* ]]; then
    for f in "${files[@]}"; do
        [[ $2 == wer || $2 == "wer-$f" ]] || continue
        run "$f" 4 wer
        python3 scripts/arm-eight/score.py clips/refs.jsonl "$f"
    done
else
    export REPORT_TIMES=1
    counts=("$2")
    if [[ $2 == all ]]; then counts=(4 2 6); fi
    for count in "${counts[@]}"; do
        for i in 1 2 3 4 5; do
            for f in "${files[@]}"; do
                run "$f" "$count" "$i"
            done
        done
    done
fi
