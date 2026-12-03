#!/usr/bin/env bash
set -u
root="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d)"
fails=0

# Fake nvidia-smi (MIB "none": the driver reports no card) and fake df.
make_stubs() {
    local dir="$1" mib="$2" cap="$3" free_gb="$4"
    mkdir -p "$dir"
    if [[ "$mib" == none ]]; then
        printf '#!/usr/bin/env bash\necho "NVIDIA-SMI has failed" >&2\nexit 9\n' > "$dir/nvidia-smi"
    else
        cat > "$dir/nvidia-smi" <<STUB
#!/usr/bin/env bash
case "\$*" in
    *compute_cap*) echo "$cap" ;;
    *) echo "NVIDIA Test Card, $mib" ;;
esac
STUB
    fi
    chmod +x "$dir/nvidia-smi"
    cat > "$dir/df" <<STUB
#!/usr/bin/env bash
echo "Filesystem 1024-blocks Used Available Capacity Mounted"
case "\${*: -1}" in
    */hf*) echo "/dev/y 99999999 1 \$((\${STUB_CACHE_FREE_GB:-$free_gb} * 1048576)) 1% /hfdisk" ;;
    *) echo "/dev/x 99999999 1 $((free_gb * 1048576)) 1% /" ;;
esac
STUB
    chmod +x "$dir/df"
}

# run_case NAME EXPECT_EXIT EXPECT_TEXT MIB CAP FREE_GB [args...]
run_case() {
    local name="$1" want="$2" text="$3" mib="$4" cap="$5" free="$6"; shift 6
    local d="$work/$name"
    make_stubs "$d/bin" "$mib" "$cap" "$free"
    local out status=0 hf="$d/hf"
    [[ -n "${SAME_DISK:-}" ]] && hf="$d/cachedir"
    mkdir -p "$hf" "$d/hf"
    [[ -n "${PREP:-}" ]] && "$PREP" "$d"
    out="$(env -i HOME="$d/home" PATH="$d/bin:/usr/bin:/bin" OZEN_HOME="$d/${OZEN_SUB:-ozen}" XDG_CONFIG_HOME="$d/cfg" \
        HF_HOME="$hf" HF_HUB_CACHE="${HUB_CACHE_SUB:+$d/$HUB_CACHE_SUB}" STUB_CACHE_FREE_GB="${CACHE_FREE_GB:-}" OZEN_SETUP_DRY_RUN=1 bash "${SETUP:-$root/server/setup.sh}" "$@" 2>&1)" || status=$?
    echo "$out" > "$d.out"
    if [[ $status != "$want" ]] || ! grep -qF -- "$text" <<<"$out"; then
        echo "FAIL $name: exit $status (want $want), wanted text: $text"
        printf '    %s\n' "${out//$'\n'/$'\n'    }"
        fails=$((fails + 1))
    else
        echo "ok   $name"
    fi
}

mkdir -p "$work/good/home"
prep_leftover() { mkdir -p "$1/ozen/venv"; }
prep_complete() {
    mkdir -p "$1/ozen/venv/bin"
    printf '#!/usr/bin/env bash\nexit 0\n' > "$1/ozen/venv/bin/python"
    chmod +x "$1/ozen/venv/bin/python"
    touch "$1/ozen/.setup-complete"
}
prep_marker_only() { mkdir -p "$1/ozen"; touch "$1/ozen/.setup-complete"; }
prep_broken_python() {
    prep_complete "$1"
    printf '#!/usr/bin/env bash\nexit 1\n' > "$1/ozen/venv/bin/python"
}
run_case good 0 "Found NVIDIA Test Card with 11.0 GB" 11264 7.5 100
grep -q 'Step 7 of 7' "$work/good.out" || { echo "FAIL good: no step messages"; fails=$((fails + 1)); }
line_of() { grep -nF -- "$1" "$work/good.out" | head -n 1 | cut -d: -f1; }
dl="$(line_of 'DRY RUN: the speech model is not downloaded')"
wt="$(line_of 'DRY RUN: the server is not started and not waited for')"
pc="$(line_of "Pairing code:  $(cat "$work/good/ozen/pairing-code")")"
[[ -n "$dl" && -n "$wt" && -n "$pc" ]] || { echo "FAIL good: the model download, the server wait and the pairing code are not all shown"; fails=$((fails + 1)); }
(( ${dl:-1} < ${wt:-0} && ${wt:-1} < ${pc:-0} )) || { echo "FAIL good: order is not model download, server wait, pairing code"; fails=$((fails + 1)); }
grep -qF 'DRY RUN: the speech model' "$work/good/ozen/setup.log" || { echo "FAIL good: setup.log lacks the model step"; fails=$((fails + 1)); }
[[ -s "$work/good/ozen/setup.log" ]] || { echo "FAIL good: no setup log"; fails=$((fails + 1)); }
[[ "$(stat -c %a "$work/good/ozen/setup.log")" == 600 ]] || { echo "FAIL good: setup.log is not mode 600"; fails=$((fails + 1)); }
good_code="$(cat "$work/good/ozen/pairing-code")"
grep -qF "$good_code" "$work/good.out" || { echo "FAIL good: terminal did not show the pairing code"; fails=$((fails + 1)); }
! grep -qF "$good_code" "$work/good/ozen/setup.log" || { echo "FAIL good: pairing code is in setup.log"; fails=$((fails + 1)); }
[[ -x "$work/good/ozen/run.sh" ]] || { echo "FAIL good: no run.sh"; fails=$((fails + 1)); }
[[ ! -e "$work/good/cfg/systemd/user/ozen-server.service" ]] || { echo "FAIL good: unit written without --service"; fails=$((fails + 1)); }
run_case small 1 "too small for Ozen" 4096 7.5 100
run_case old 1 "too old for Ozen" 11264 6.1 100
run_case nocard 1 "--cpu" none 0 100
run_case lowdisk 1 "needs about 5 GB of free space for" 11264 7.5 3
CACHE_FREE_GB=1 run_case lowcache 1 "speech models in" 11264 7.5 100
SAME_DISK=1 run_case lowdisk-same-disk 1 "needs about 7 GB of free space" 11264 7.5 6
SAME_DISK=1 run_case bigcard-8gb-free 0 "Enough free space for the 7 GB" 11264 7.5 8
SAME_DISK=1 HUB_CACHE_SUB=hf CACHE_FREE_GB=1 run_case hub-cache-other-disk 1 "speech models in" 11264 7.5 100
run_case nocap 1 "compute capability" 11264 "" 100
SAME_DISK=1 run_case lowdisk-same-disk-small-card 1 "needs about 7 GB of free space" 6144 7.5 6
PREP=prep_leftover run_case leftover-venv 1 "needs about 5 GB of free space for" 11264 7.5 3
PREP=prep_complete run_case complete-venv 0 "already installed here" 11264 7.5 1
PREP=prep_marker_only run_case marker-without-venv 1 "needs about 5 GB of free space for" 11264 7.5 1
PREP=prep_broken_python run_case marker-with-broken-python 1 "needs about 5 GB of free space for" 11264 7.5 1
run_case cpu 0 "graphics card is not checked" none 0 100 --cpu
run_case cpu-lowdisk 1 "needs about 2 GB of free space for" none 0 1 --cpu
run_case badflag 2 "Unknown option" 11264 7.5 100 --nope

# --service: unit written, pairing code kept on a re-run, files updated.
run_case svc 0 "ozen-server.service" 11264 7.5 100 --service
unit="$work/svc/cfg/systemd/user/ozen-server.service"
grep -q "^export HF_HOME=" "$work/svc/ozen/run.sh" || { echo "FAIL svc: run.sh does not keep the model folder setting"; fails=$((fails + 1)); }
OZEN_SUB="oz en" run_case svc-space 0 "ozen-server.service" 11264 7.5 100 --service
grep -qF "ExecStart=\"$work/svc-space/oz en/run.sh\"" "$work/svc-space/cfg/systemd/user/ozen-server.service" || { echo "FAIL svc-space: ExecStart not quoted"; fails=$((fails + 1)); }
grep -qF "ExecStart=\"$work/svc/ozen/run.sh\"" "$unit" || { echo "FAIL svc: ExecStart"; fails=$((fails + 1)); }
grep -q '^Restart=always$' "$unit" || { echo "FAIL svc: Restart"; fails=$((fails + 1)); }
grep -q '^WantedBy=default.target$' "$unit" || { echo "FAIL svc: WantedBy"; fails=$((fails + 1)); }
code1="$(cat "$work/svc/ozen/pairing-code")"
echo stale > "$work/svc/ozen/ozen_server.py"
d="$work/svc"
env -i HOME="$d/home" PATH="$d/bin:/usr/bin:/bin" OZEN_HOME="$d/ozen" XDG_CONFIG_HOME="$d/cfg" OZEN_SETUP_DRY_RUN=1 bash "${SETUP:-$root/server/setup.sh}" --service > "$work/rerun.out" 2>&1
grep -qF "Pairing code:  $code1" "$work/rerun.out" || { echo "FAIL rerun: printed code differs"; fails=$((fails + 1)); }
[[ "$(cat "$d/ozen/pairing-code")" == "$code1" ]] || { echo "FAIL rerun: pairing code changed"; fails=$((fails + 1)); }
cmp -s "$root/server/ozen_server.py" "$d/ozen/ozen_server.py" || { echo "FAIL rerun: server file not updated"; fails=$((fails + 1)); }

rm -rf "$work"
if (( fails > 0 )); then echo "$fails check(s) failed"; exit 1; fi
echo "all checks passed"
