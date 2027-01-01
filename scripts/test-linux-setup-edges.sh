#!/usr/bin/env bash
set -u
root="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d)"
fails=0
trap 'rm -rf "$work"' EXIT

check() {
    local name="$1"; shift
    "$@" || { echo "FAIL $name"; fails=$((fails + 1)); return 0; }
    echo "ok   $name"
}
out_has() { grep -qF -- "$1" "$out_file"; }
out_lacks() { ! grep -qF -- "$1" "$out_file"; }

stubs() {
    local dir="$1" mib="$2" state="${3:-inactive}"
    mkdir -p "$dir"
    cat > "$dir/nvidia-smi" <<STUB
#!/usr/bin/env bash
case "\$*" in
    *compute_cap*) echo 7.5 ;;
    *) echo "NVIDIA Test Card, $mib" ;;
esac
STUB
    cat > "$dir/systemctl" <<STUB
#!/usr/bin/env bash
case "\$*" in
    *is-active*) echo "$state"; exit 3 ;;
esac
exit 0
STUB
    chmod +x "$dir/nvidia-smi" "$dir/systemctl"
}

real_python_stubs() {
    local dir="$1"
    cat > "$dir/python3" <<'STUB'
#!/usr/bin/env bash
case "$1" in
    -c) [[ "$2" == *ensurepip* ]] || exec /usr/bin/python3 -c "import sys; sys.base_prefix='$STUB_PREFIX'; $2" ;;
    -m) mkdir -p "$3/bin"; printf '#!/usr/bin/env bash\ntouch "$HOME/pip-ran"\n' > "$3/bin/pip"; cp "$(dirname "$0")/venv-python" "$3/bin/python"; chmod +x "$3/bin/pip" "$3/bin/python" ;;
esac
STUB
    cat > "$dir/venv-python" <<'STUB'
#!/usr/bin/env bash
case "$1" in
    -c) case "$2" in
        *secrets*) echo stub-code-123456 ;;
        *) exec /usr/bin/python3 -c "import sys; sys._base_executable='$STUB_BASE'; $2" ;;
    esac ;;
    */wait_ready.py) [[ -e "$STUB_ANSWERS" ]] || exit 1 ;;
esac
exit 0
STUB
    chmod +x "$dir/python3" "$dir/venv-python"
}

run_setup() {
    local d="$1"; shift
    ( cd "${SETUP_CWD:-.}" && env -i HOME="$d/home" USER=tester PATH="$d/bin:/usr/bin:/bin" OZEN_HOME="${HOME_ARG:-$d/ozen}" XDG_CONFIG_HOME="$d/cfg" HF_HOME="$d/hf" \
        STUB_PREFIX="${PREFIX_ARG:-/usr}" STUB_BASE="${BASE_ARG:-/usr/bin/python3}" STUB_ANSWERS="$d/answers" OZEN_SETUP_DRY_RUN="${DRY:-0}" bash "$root/server/setup.sh" "$@" < /dev/null > "$out_file" 2>&1 )
}

d="$work/refused"
mkdir -p "$d/home" "$d/cfg"
stubs "$d/bin" 4096
out_file="$d.out"
DRY=1 run_setup "$d"; st=$?
check refused-card-exits-1 test "$st" = 1
DRY=1 run_setup "$d" --uninstall --yes; st=$?
check refused-card-uninstall-exits-0 test "$st" = 0
check refused-card-uninstall-does-not-refuse out_lacks "Refusing to remove"
check refused-card-folder-gone test ! -e "$d/ozen"
mkdir -p "$d/ozen"
echo stranger > "$d/ozen/notes.txt"
echo log > "$d/ozen/setup.log"
DRY=1 run_setup "$d" --uninstall --yes; st=$?
check log-and-stranger-file-refused test "$st" = 1
check log-and-stranger-file-kept test -f "$d/ozen/notes.txt"

for location in prefix executable persistent; do
    d="$work/python-$location"
    mkdir -p "$d/home" "$d/cfg/systemd/user"
    stubs "$d/bin" 11264 active
    real_python_stubs "$d/bin"
    ln -s /bin/true "$d/bin/loginctl"
    unit="$d/cfg/systemd/user/ozen-server.service"
    echo original > "$unit"
    touch "$d/answers"
    out_file="$d.out"
    case "$location" in
        prefix) PREFIX_ARG=/tmp/python run_setup "$d" --service; st=$? ;;
        executable) BASE_ARG=/var/tmp/python/bin/python3 run_setup "$d" --service; st=$? ;;
        persistent) run_setup "$d" --service; st=$? ;;
    esac
    if [[ "$location" == persistent ]]; then
        check persistent-python-accepted test "$st" = 0
        check persistent-python-installed test -f "$d/ozen/.setup-complete"
    else
        check "$location-refused" test "$st" = 1
        check "$location-explained" out_has "temporary folder"
        check "$location-before-downloads" test ! -e "$d/home/pip-ran"
        check "$location-service-untouched" grep -qx original "$unit"
        if [[ "$location" == prefix ]]; then
            check prefix-before-venv test ! -e "$d/ozen/venv"
        fi
    fi
done

d="$work/service-update"
mkdir -p "$d/home" "$d/cfg/systemd/user"
stubs "$d/bin" 11264 active
real_python_stubs "$d/bin"
printf '[Unit]\nDescription=Ozen server (live captions for the phone)\n' > "$d/cfg/systemd/user/ozen-server.service"
touch "$d/answers"
out_file="$d.out"
run_setup "$d"; st=$?
check service-update-plain-exits-1 test "$st" = 1
check service-update-plain-names-the-service out_has "background service"
check service-update-plain-says-service-flag out_has "--service"
rm -f "$d/cfg/systemd/user/ozen-server.service"
stubs "$d/bin" 11264 inactive
run_setup "$d"; st=$?
check other-server-plain-exits-1 test "$st" = 1
check other-server-plain-keeps-old-message out_has "Something else is already answering"
check other-server-plain-no-service-hint out_lacks "background service"

d="$work/spelling"
mkdir -p "$d/home" "$d/cfg" "$d/ozen" "$d/bin"
stubs "$d/bin" 11264
out_file="$d.out"
printf '#!/usr/bin/env bash\nsleep 300\n' > "$d/ozen/run.sh"
chmod +x "$d/ozen/run.sh"
ln -s "$d/ozen" "$d/link"
launch() {
    setsid "$1" > /dev/null 2>&1 < /dev/null &
    echo "$!" > "$d/ozen/server.pid"
    disown
    sleep 1
    launched="$(cat "$d/ozen/server.pid")"
}
launch "$d/ozen//run.sh"
check slash-server-running test -d "/proc/$launched"
DRY=1 HOME_ARG="$d/ozen" run_setup "$d" --uninstall --yes; st=$?
check slash-uninstall-exits-0 test "$st" = 0
check slash-uninstall-stopped-the-server test ! -d "/proc/$launched"
kill -KILL -- "-$launched" 2>/dev/null || true

mkdir -p "$d/ozen"
printf '#!/usr/bin/env bash\nsleep 300\n' > "$d/ozen/run.sh"
chmod +x "$d/ozen/run.sh"
launch "$d/link/run.sh"
check link-server-running test -d "/proc/$launched"
DRY=1 HOME_ARG="$d/ozen" run_setup "$d" --uninstall --yes; st=$?
check link-uninstall-exits-0 test "$st" = 0
check link-uninstall-stopped-the-server test ! -d "/proc/$launched"
kill -KILL -- "-$launched" 2>/dev/null || true

rm -rf "$d/other"
mkdir -p "$d/other" "$d/ozen"
printf '#!/usr/bin/env bash\nsleep 300\n' > "$d/other/run.sh"
chmod +x "$d/other/run.sh"
printf '#!/usr/bin/env bash\nsleep 300\n' > "$d/ozen/run.sh"
chmod +x "$d/ozen/run.sh"
( cd "$d/other" || exit 1; setsid ./run.sh > /dev/null 2>&1 < /dev/null & echo "$!" > "$d/ozen/server.pid" )
sleep 1
launched="$(cat "$d/ozen/server.pid")"
check relative-elsewhere-running test -d "/proc/$launched"
SETUP_CWD="$d/ozen" DRY=1 HOME_ARG="$d/ozen" run_setup "$d" --uninstall --yes; st=$?
check relative-elsewhere-left-running test -d "/proc/$launched"
kill -KILL -- "-$launched" 2>/dev/null || true

mkdir -p "$d/ozen"
printf '#!/usr/bin/env bash\nsleep 300\n' > "$d/ozen/run.sh"
chmod +x "$d/ozen/run.sh"
( cd "$d/ozen" || exit 1; setsid ./run.sh > /dev/null 2>&1 < /dev/null & echo "$!" > "$d/ozen/server.pid" )
sleep 1
launched="$(cat "$d/ozen/server.pid")"
check relative-own-running test -d "/proc/$launched"
SETUP_CWD="$d/other" DRY=1 HOME_ARG="$d/ozen" run_setup "$d" --uninstall --yes; st=$?
check relative-own-uninstall-exits-0 test "$st" = 0
check relative-own-stopped test ! -d "/proc/$launched"
kill -KILL -- "-$launched" 2>/dev/null || true

if (( fails > 0 )); then echo "$fails check(s) failed"; exit 1; fi
echo "all checks passed"
