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
    cat > "$dir/systemctl" <<'STUB'
#!/usr/bin/env bash
case "$*" in
    *is-active*) echo "${STUB_UNIT_STATE:-inactive}"; exit 3 ;;
esac
exit "${STUB_SYSTEMCTL_FAIL:-0}"
STUB
    chmod +x "$dir/systemctl"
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
grep -qF -- "$good_code" "$work/good.out" || { echo "FAIL good: terminal did not show the pairing code"; fails=$((fails + 1)); }
! grep -qF -- "$good_code" "$work/good/ozen/setup.log" || { echo "FAIL good: pairing code is in setup.log"; fails=$((fails + 1)); }
[[ -x "$work/good/ozen/run.sh" ]] || { echo "FAIL good: no run.sh"; fails=$((fails + 1)); }
cmp -s "$root/server/enhance.py" "$work/good/ozen/enhance.py" || { echo "FAIL good: missing audio enhancer"; fails=$((fails + 1)); }
cmp -s "$root/LICENSE" "$work/good/ozen/LICENSE" || { echo "FAIL good: repository license missing"; fails=$((fails + 1)); }
version_is() { # version_is NAME CASE WANTED
    local got
    got="$(cat "$work/$2/ozen/VERSION" 2>/dev/null || true)"
    if [[ "$got" == "$3" ]]; then echo "ok   $1"; else echo "FAIL $1: VERSION is '$got', want '$3'"; fails=$((fails + 1)); fi
}
copy_server() { mkdir -p "$1"; cp "$root"/server/*.py "$root"/server/*.sh "$root/server/call-page.html" "$root/server/requirements.txt" "$1/"; }
copy_server "$work/server"
echo unrelated > "$work/LICENSE"
SETUP="$work/server/setup.sh" run_case ver-plain 0 "Step 7 of 7" 11264 7.5 100
version_is release-without-git-is-dev ver-plain dev
[[ ! -e "$work/ver-plain/ozen/LICENSE" ]] || { echo "FAIL ver-plain: copied an unrelated license"; fails=$((fails + 1)); }
copy_server "$work/src-stamped"
cp "$root/LICENSE" "$work/src-stamped/"
echo v0.4.130 > "$work/src-stamped/VERSION"
SETUP="$work/src-stamped/setup.sh" run_case ver-stamped 0 "Step 7 of 7" 11264 7.5 100
version_is release-from-the-stamp ver-stamped v0.4.130
cmp -s "$root/LICENSE" "$work/ver-stamped/ozen/LICENSE" || { echo "FAIL ver-stamped: packaged license missing"; fails=$((fails + 1)); }
archive_version_case() {
    local name="$1" src="$work/$2/server"
    copy_server "$src"
    if [[ $# == 4 ]]; then printf '%s\n' "$4" > "$src/VERSION"; fi
    SETUP="$src/setup.sh" run_case "$name" 0 "Step 7 of 7" 11264 7.5 100
    version_is "$name-version" "$name" "$3"
}
archive_version_case ver-source-archive ozen-0.4.128 v0.4.128
archive_version_case ver-tagged-archive "source copies/ozen-v1.2.345" v1.2.345
archive_version_case ver-stamp-wins ozen-0.4.129 v0.4.130 v0.4.130
archive_version_case ver-unrelated-folder other-ozen-0.4.128 dev
archive_version_case ver-branch-suffix ozen-0.4.128-local dev
archive_version_case ver-nested-folder ozen-0.4.128/tools dev
mkdir -p "$work/ozen-0.4.127/.git"
archive_version_case ver-untracked-checkout ozen-0.4.127 dev
copy_server "$work/src-git/server"
git_in() { git -C "$work/src-git" -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false -c tag.gpgsign=false "$@"; }
git_in init -q
git_in add server
git_in commit -qm one
git_in tag v0.4.130
git_in commit -qm two --allow-empty
git_in tag notes
echo stale > "$work/src-git/server/VERSION"
SETUP="$work/src-git/server/setup.sh" run_case ver-git 0 "Step 7 of 7" 11264 7.5 100
version_is release-from-the-checkout ver-git "$(git_in describe --tags --match 'v[0-9]*')"
copy_server "$work/src-git/unpacked"
SETUP="$work/src-git/unpacked/setup.sh" run_case ver-inside-another-repo 0 "Step 7 of 7" 11264 7.5 100
version_is release-of-another-repository-is-not-taken ver-inside-another-repo dev
[[ ! -e "$work/good/cfg/systemd/user/ozen-server.service" ]] || { echo "FAIL good: unit written without --service"; fails=$((fails + 1)); }
prep_dash_code() { mkdir -p "$1/ozen"; echo "-dash-code-abc" > "$1/ozen/pairing-code"; }
PREP=prep_dash_code run_case dash-code 0 "Pairing code:  -dash-code-abc" 11264 7.5 100
! grep -qF -- "-dash-code-abc" "$work/dash-code/ozen/setup.log" || { echo "FAIL dash-code: pairing code is in setup.log"; fails=$((fails + 1)); }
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

check() { # check NAME CONDITION-COMMAND...
    local name="$1"; shift
    "$@" || { echo "FAIL $name"; fails=$((fails + 1)); return 0; }
    echo "ok   $name"
}
prep_old_options() {
    mkdir -p "$1/ozen" "$1/cfg/systemd/user"
    printf '%s\n' '    venv/bin/python ozen_server.py --host 127.0.0.1 "$@" || status=$?' > "$1/ozen/run.sh"
    printf '[Service]\nExecStart="%s/ozen/run.sh" --final-model "my choice"\n' "$1" > "$1/cfg/systemd/user/ozen-server.service"
}
PREP=prep_old_options run_case options 0 "ozen-server.service" 11264 7.5 100 --service
opts="$work/options/ozen/options.txt"
check options-host grep -qF -- '--host 127.0.0.1' "$opts"
check options-service grep -qF -- 'my choice' "$opts"
check options-launch grep -qF -- '@options.txt "$@"' "$work/options/ozen/run.sh"
printf '%s\n' '--host 127.0.0.1' '--beam 3' > "$opts"
cp "$opts" "$work/saved"
run_case options 0 "ozen-server.service" 11264 7.5 100 --service
check options-unchanged cmp "$opts" "$work/saved"

uninst() { # uninst DIR ARGS... ; stdin is closed, output in $work/uninst.out
    local d="$1"; shift
    env -i HOME="$d/home" PATH="$d/bin:/usr/bin:/bin" OZEN_HOME="${UN_HOME:-$d/ozen}" XDG_CONFIG_HOME="$d/cfg" \
        HF_HOME="${UN_HF-$d/hf}" HF_HUB_CACHE="${UN_HUB:-}" STUB_SYSTEMCTL_FAIL="${STUB_SYSTEMCTL_FAIL:-0}" STUB_UNIT_STATE="${STUB_UNIT_STATE:-inactive}" OZEN_SETUP_DRY_RUN=1 bash "$root/server/setup.sh" "$@" < /dev/null > "$work/uninst.out" 2>&1
}
out_has() { grep -qF -- "$1" "$work/uninst.out"; }

run_case un-setup 0 "ozen-server.service" 11264 7.5 100 --service
d="$work/un-setup"
mkdir -p "$d/hf/hub/models--ivrit-ai--whisper-large-v3-turbo-ct2" "$d/hf/hub/models--someone--else-model" "$d/cfg/systemd/user"
head -c 2000000 /dev/zero > "$d/hf/hub/models--ivrit-ai--whisper-large-v3-turbo-ct2/blob"
echo keep > "$d/hf/hub/models--someone--else-model/blob"
printf '[Unit]\nDescription=Somebody else\n' > "$d/cfg/systemd/user/other.service"
uninst "$d" --uninstall; st=$?
check un-needs-yes-without-keyboard test "$st" = 1
check un-needs-yes-keeps-folder test -d "$d/ozen"
check un-needs-yes-says-so out_has "Run again with --yes"
uninst "$d" --uninstall --yes; st=$?
check un-exits-0 test "$st" = 0
check un-folder-gone test ! -e "$d/ozen"
check un-unit-gone test ! -e "$d/cfg/systemd/user/ozen-server.service"
check un-other-unit-kept test -f "$d/cfg/systemd/user/other.service"
check un-says-removed out_has "Removed:"
check un-says-left-alone out_has "Left alone:"
check un-models-kept test -d "$d/hf/hub/models--ivrit-ai--whisper-large-v3-turbo-ct2"
check un-models-hint out_has "--remove-models"
uninst "$d" --uninstall --yes; st=$?
check un-second-run-exits-0 test "$st" = 0
check un-second-run-says-nothing out_has "nothing to remove"
uninst "$d" --uninstall --yes --remove-models; st=$?
check un-models-flag-exits-0 test "$st" = 0
check un-models-removed test ! -e "$d/hf/hub/models--ivrit-ai--whisper-large-v3-turbo-ct2"
check un-other-model-kept test -f "$d/hf/hub/models--someone--else-model/blob"
uninst "$d" --uninstall --yes --remove-models; st=$?
check un-models-second-run-exits-0 test "$st" = 0

run_case un-svc 0 "ozen-server.service" 11264 7.5 100 --service
d="$work/un-svc"
STUB_SYSTEMCTL_FAIL=1 STUB_UNIT_STATE=active uninst "$d" --uninstall --yes; st=$?
check un-service-still-running-exits-1 test "$st" = 1
check un-service-still-running-keeps-folder test -d "$d/ozen"
check un-service-still-running-keeps-unit test -f "$d/cfg/systemd/user/ozen-server.service"
check un-service-still-running-says-so out_has "Could not stop the Ozen service"
STUB_SYSTEMCTL_FAIL=1 STUB_UNIT_STATE=unreachable uninst "$d" --uninstall --yes; st=$?
check un-service-no-answer-exits-1 test "$st" = 1
check un-service-no-answer-keeps-folder test -d "$d/ozen"
STUB_SYSTEMCTL_FAIL=1 STUB_UNIT_STATE=inactive uninst "$d" --uninstall --yes; st=$?
check un-service-already-stopped-exits-0 test "$st" = 0
check un-service-already-stopped-folder-gone test ! -e "$d/ozen"

run_case un-inside 0 "Set up in" 11264 7.5 100
d="$work/un-inside"
mkdir -p "$d/ozen/hf/hub/models--ivrit-ai--whisper-large-v3-turbo-ct2"
head -c 1000000 /dev/zero > "$d/ozen/hf/hub/models--ivrit-ai--whisper-large-v3-turbo-ct2/blob"
UN_HF="$d/ozen/hf" uninst "$d" --uninstall --yes; st=$?
check un-inside-exits-0 test "$st" = 0
check un-inside-models-kept test -f "$d/ozen/hf/hub/models--ivrit-ai--whisper-large-v3-turbo-ct2/blob"
check un-inside-install-files-gone test ! -e "$d/ozen/run.sh" -a ! -e "$d/ozen/pairing-code" -a ! -e "$d/ozen/venv"
check un-inside-says-kept out_has "kept"
uninst "$d" --uninstall --yes; st=$?
check un-inside-second-run-exits-0 test "$st" = 0
check un-inside-second-run-keeps-models test -d "$d/ozen/hf"
UN_HF="$d/ozen/hf" uninst "$d" --uninstall --yes --remove-models; st=$?
check un-inside-remove-models-exits-0 test "$st" = 0
check un-inside-remove-models-folder-gone test ! -e "$d/ozen"

run_case un-inside2 0 "Set up in" 11264 7.5 100
d="$work/un-inside2"
mkdir -p "$d/ozen/hf/hub/models--ivrit-ai--whisper-large-v3-turbo-ct2"
UN_HF="$d/ozen/hf" uninst "$d" --uninstall --yes --remove-models; st=$?
check un-inside-first-remove-models-exits-0 test "$st" = 0
check un-inside-first-remove-models-gone test ! -e "$d/ozen"

run_case un-direct 0 "Set up in" 11264 7.5 100
d="$work/un-direct"
mkdir -p "$d/ozen/models--ivrit-ai--whisper-large-v3-turbo-ct2/snapshots"
head -c 1000000 /dev/zero > "$d/ozen/models--ivrit-ai--whisper-large-v3-turbo-ct2/blob"
UN_HUB="$d/ozen" uninst "$d" --uninstall --yes; st=$?
check un-direct-exits-0 test "$st" = 0
check un-direct-models-kept test -f "$d/ozen/models--ivrit-ai--whisper-large-v3-turbo-ct2/blob"
check un-direct-install-files-gone test ! -e "$d/ozen/run.sh" -a ! -e "$d/ozen/pairing-code" -a ! -e "$d/ozen/venv"
check un-direct-says-kept out_has "kept"
UN_HUB="$d/ozen" uninst "$d" --uninstall --yes --remove-models; st=$?
check un-direct-remove-models-exits-0 test "$st" = 0
check un-direct-remove-models-folder-gone test ! -e "$d/ozen"

run_case un-eval 0 "Set up in" 11264 7.5 100
d="$work/un-eval"
rm -f "$d/ozen/.cache-paths"
printf '#!/usr/bin/env bash\nexport HF_HOME=%s(touch "%s/canary")\n' '$' "$d" > "$d/ozen/run.sh"
UN_HF="" uninst "$d" --uninstall --yes; st=$?
check un-eval-exits-0 test "$st" = 0
check un-eval-runs-no-code test ! -e "$d/canary"
check un-eval-says-so out_has "safely"

OZEN_SUB='ozen[1]' run_case un-bracket-hf 0 "Set up in" 11264 7.5 100
d="$work/un-bracket-hf"
mkdir -p "$d/ozen[1]/hf/hub/models--ivrit-ai--whisper-large-v3-turbo-ct2"
echo model > "$d/ozen[1]/hf/hub/models--ivrit-ai--whisper-large-v3-turbo-ct2/blob"
UN_HOME="$d/ozen[1]" UN_HF="$d/ozen[1]/hf" uninst "$d" --uninstall --yes; st=$?
check un-bracket-hf-exits-0 test "$st" = 0
check un-bracket-hf-models-kept test -f "$d/ozen[1]/hf/hub/models--ivrit-ai--whisper-large-v3-turbo-ct2/blob"

run_case un-nested 0 "Set up in" 11264 7.5 100
d="$work/un-nested"
mkdir -p "$d/ozen/cache/nested/hub/models--ivrit-ai--whisper-large-v3-turbo-ct2"
echo model > "$d/ozen/cache/nested/hub/models--ivrit-ai--whisper-large-v3-turbo-ct2/blob"
UN_HF="$d/ozen/cache/nested" uninst "$d" --uninstall --yes; st=$?
check un-nested-exits-0 test "$st" = 0
check un-nested-models-kept test -f "$d/ozen/cache/nested/hub/models--ivrit-ai--whisper-large-v3-turbo-ct2/blob"
check un-nested-install-files-gone test ! -e "$d/ozen/run.sh" -a ! -e "$d/ozen/venv"
UN_HF="" uninst "$d" --uninstall --yes; st=$?
check un-nested-second-exits-0 test "$st" = 0
check un-nested-second-models-kept test -f "$d/ozen/cache/nested/hub/models--ivrit-ai--whisper-large-v3-turbo-ct2/blob"
UN_HF="" uninst "$d" --uninstall --yes --remove-models; st=$?
check un-nested-remove-models-exits-0 test "$st" = 0
check un-nested-remove-models-folder-gone test ! -e "$d/ozen"

run_case un-marker-fail 0 "Set up in" 11264 7.5 100
d="$work/un-marker-fail"
mkdir -p "$d/ozen/cache/nested/hub/models--ivrit-ai--whisper-large-v3-turbo-ct2" "$d/ozen/.ozen-install.new"
echo model > "$d/ozen/cache/nested/hub/models--ivrit-ai--whisper-large-v3-turbo-ct2/blob"
printf 'cache\n' > "$d/ozen/.ozen-install"
UN_HF="$d/ozen/cache/nested" uninst "$d" --uninstall --yes; st=$?
check un-marker-fail-exits-1 test "$st" = 1
check un-marker-fail-keeps-install-files test -f "$d/ozen/run.sh" -a -f "$d/ozen/pairing-code"
check un-marker-fail-keeps-old-marker test "$(cat "$d/ozen/.ozen-install")" = cache
check un-marker-fail-says-so out_has "Nothing was removed"

mkdir -p "$work/un-empty-marker/home/ozen/models--someone--else"
echo model > "$work/un-empty-marker/home/ozen/models--someone--else/blob"
: > "$work/un-empty-marker/home/ozen/.ozen-install"
UN_HUB="$work/un-empty-marker/home/ozen" UN_HOME="$work/un-empty-marker/home/ozen" uninst "$work/un-empty-marker" --uninstall --yes --remove-models; st=$?
check un-empty-marker-refused test "$st" = 1
check un-empty-marker-kept test -f "$work/un-empty-marker/home/ozen/models--someone--else/blob"

mkdir -p "$work/un-stranger/home/ozen/models--someone--else"
echo model > "$work/un-stranger/home/ozen/models--someone--else/blob"
UN_HUB="$work/un-stranger/home/ozen" UN_HOME="$work/un-stranger/home/ozen" uninst "$work/un-stranger" --uninstall --yes --remove-models; st=$?
check un-stranger-refused test "$st" = 1
check un-stranger-kept test -f "$work/un-stranger/home/ozen/models--someone--else/blob"

OZEN_SUB='ozen[1]' run_case un-bracket 0 "Set up in" 11264 7.5 100
d="$work/un-bracket"
mkdir -p "$d/ozen[1]/models--ivrit-ai--whisper-large-v3-turbo-ct2"
echo model > "$d/ozen[1]/models--ivrit-ai--whisper-large-v3-turbo-ct2/blob"
UN_HOME="$d/ozen[1]" UN_HUB="$d/ozen[1]" uninst "$d" --uninstall --yes; st=$?
check un-bracket-exits-0 test "$st" = 0
check un-bracket-models-kept test -f "$d/ozen[1]/models--ivrit-ai--whisper-large-v3-turbo-ct2/blob"
check un-bracket-marker-written test -f "$d/ozen[1]/.ozen-install"
UN_HOME="$d/ozen[1]" UN_HUB="$d/ozen[1]" uninst "$d" --uninstall --yes --remove-models; st=$?
check un-bracket-remove-models-exits-0 test "$st" = 0
check un-bracket-folder-gone test ! -e "$d/ozen[1]"

run_case un-two 0 "Set up in" 11264 7.5 100
d="$work/un-two"
mkdir -p "$d/ozen/cache-a/hub/models--ivrit-ai--whisper-large-v3-turbo-ct2" "$d/ozen/cache-b/models--ivrit-ai--whisper-large-v3-ct2"
echo a > "$d/ozen/cache-a/hub/models--ivrit-ai--whisper-large-v3-turbo-ct2/blob"
echo b > "$d/ozen/cache-b/models--ivrit-ai--whisper-large-v3-ct2/blob"
UN_HF="$d/ozen/cache-a" uninst "$d" --uninstall --yes; st=$?
check un-two-exits-0 test "$st" = 0
check un-two-first-kept test -f "$d/ozen/cache-a/hub/models--ivrit-ai--whisper-large-v3-turbo-ct2/blob"
check un-two-second-kept test -f "$d/ozen/cache-b/models--ivrit-ai--whisper-large-v3-ct2/blob"

run_case un-proc 0 "Set up in" 11264 7.5 100
d="$work/un-proc"
printf '#!/usr/bin/env bash\nsleep 300\n' > "$d/ozen/run.sh"
chmod +x "$d/ozen/run.sh"
setsid "$d/ozen/run.sh" > /dev/null 2>&1 < /dev/null &
echo "$!" > "$d/ozen/server.pid"
sleep 1
launcher="$(cat "$d/ozen/server.pid")"
check un-proc-running test -d "/proc/$launcher"
UN_HF="$d/hf" uninst "$d" --uninstall --yes; st=$?
check un-proc-exits-0 test "$st" = 0
check un-proc-stopped test ! -d "/proc/$launcher"
check un-proc-folder-gone test ! -e "$d/ozen"

run_case un-proc-other 0 "Set up in" 11264 7.5 100
d="$work/un-proc-other"
setsid sleep 300 > /dev/null 2>&1 < /dev/null &
other_pid=$!
echo "$other_pid" > "$d/ozen/server.pid"
UN_HF="$d/hf" uninst "$d" --uninstall --yes; st=$?
check un-proc-other-exits-0 test "$st" = 0
check un-proc-other-not-killed test -d "/proc/$other_pid"
kill "$other_pid" 2>/dev/null || true

mkdir -p "$work/un-bad/home" "$work/un-bad/stranger"
echo precious > "$work/un-bad/stranger/notes.txt"
for bad in "$work/un-bad/home" "/" "$work/un-bad" "$work/un-bad/stranger"; do
    UN_HOME="$bad" uninst "$work/un-bad" --uninstall --yes; st=$?
    check "un-refuses-$bad" test "$st" = 1
    check "un-refuses-$bad-says-so" out_has "Refusing to remove"
done
check un-refused-home-intact test -d "$work/un-bad/home"
check un-refused-stranger-intact test -f "$work/un-bad/stranger/notes.txt"
uninst "$work/un-bad" --yes; st=$?
check un-yes-alone-refused test "$st" = 2
uninst "$work/un-bad" --uninstall --cpu; st=$?
check un-with-cpu-refused test "$st" = 2

# A real (not dry) --service run on top of a server an earlier plain run started:
# that server holds the port, so the service could not start, yet setup said it answers.
d="$work/svc-over-plain"
make_stubs "$d/bin" 11264 7.5 100
cat > "$d/bin/python3" <<'STUB'
#!/usr/bin/env bash
case "$1" in
    -c) exit 0 ;;
    -m) mkdir -p "$3/bin"; printf '#!/usr/bin/env bash\nexit 0\n' > "$3/bin/pip"; cp "$(dirname "$0")/venv-python" "$3/bin/python"; chmod +x "$3/bin/pip" "$3/bin/python" ;;
esac
STUB
cat > "$d/bin/venv-python" <<'STUB'
#!/usr/bin/env bash
case "$1" in
    -c) case "$2" in *secrets*) echo stub-code-1234 ;; esac ;;
    */pairing.py) echo "No home address" >&2; exit 1 ;;
    */wait_ready.py) [[ -e "$STUB_ANSWERS" ]] || exit 1 ;;
esac
exit 0
STUB
cat > "$d/bin/systemctl" <<'STUB'
#!/usr/bin/env bash
echo "$*" >> "$STUB_SYSTEMCTL_LOG"
exit 0
STUB
printf '#!/usr/bin/env bash\nexit 0\n' > "$d/bin/loginctl"
chmod +x "$d/bin/python3" "$d/bin/venv-python" "$d/bin/systemctl" "$d/bin/loginctl"
mkdir -p "$d/ozen" "$d/home" "$d/cfg"
printf '#!/usr/bin/env bash\nsleep 300\n' > "$d/ozen/run.sh"
chmod +x "$d/ozen/run.sh"
setsid "$d/ozen/run.sh" > /dev/null 2>&1 < /dev/null &
echo "$!" > "$d/ozen/server.pid"
disown
sleep 1
earlier="$(cat "$d/ozen/server.pid")"
touch "$d/answers"
st=0
env -i HOME="$d/home" USER=tester PATH="$d/bin:/usr/bin:/bin" OZEN_HOME="$d/ozen" XDG_CONFIG_HOME="$d/cfg" HF_HOME="$d/hf" \
    STUB_ANSWERS="$d/answers" STUB_SYSTEMCTL_LOG="$d/systemctl.log" bash "$root/server/setup.sh" --service < /dev/null > "$d.out" 2>&1 || st=$?
check svc-over-plain-exits-0 test "$st" = 0
check pairing-failure-explained grep -q "No home address" "$d.out"
check pairing-failure-manual-code grep -q "Pairing code:  stub-code-1234" "$d.out"
check pairing-failure-manual-steps grep -q "Settings, Transcription engine, Home computer" "$d.out"
check svc-over-plain-restarts-service grep -q "restart ozen-server" "$d/systemctl.log"
check svc-over-plain-earlier-server-stopped test ! -d "/proc/$earlier"
kill -KILL -- "-$earlier" 2>/dev/null || true

rm -rf "$work"
if (( fails > 0 )); then echo "$fails check(s) failed"; exit 1; fi
echo "all checks passed"
