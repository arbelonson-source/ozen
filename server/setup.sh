#!/usr/bin/env bash
set -euo pipefail

# OZEN_SETUP_DRY_RUN=1 runs the checks and writes the files, but downloads
# nothing and starts nothing (used by the tests).
here="$(cd "$(dirname "$0")" && pwd)"
home_dir="${OZEN_HOME:-$HOME/ozen-server}"
dry="${OZEN_SETUP_DRY_RUN:-0}"
cpu=0
service=0
uninstall=0
assume_yes=0
remove_models=0
for arg in "$@"; do
    case "$arg" in
        --cpu) cpu=1 ;;
        --service) service=1 ;;
        --uninstall) uninstall=1 ;;
        --yes) assume_yes=1 ;;
        --remove-models) remove_models=1 ;;
        *) echo "Unknown option: $arg (use --cpu and/or --service, or --uninstall with --yes and --remove-models)" >&2; exit 2 ;;
    esac
done
if (( ! uninstall && (assume_yes || remove_models) )); then
    echo "--yes and --remove-models only go with --uninstall" >&2
    exit 2
fi
if (( uninstall && (cpu || service) )); then
    echo "--uninstall can't be combined with --cpu or --service" >&2
    exit 2
fi

# Removes what this script created: the service, the install folder and,
# only when asked, the speech models Ozen downloaded. Safe to run twice.
# The server started by this setup without --service: its launcher's id is
# kept in server.pid, and counts as ours only while that process is run.sh
# of this folder.
ours_running() {
    local pid
    [[ -f "$1/server.pid" ]] || return 1
    pid="$(cat "$1/server.pid" 2>/dev/null || true)"
    [[ "$pid" =~ ^[0-9]+$ ]] || return 1
    [[ -r "/proc/$pid/cmdline" ]] || return 1
    local arg want proc_dir
    want="$(realpath -m -- "$1/run.sh")"
    proc_dir="$(readlink -- "/proc/$pid/cwd" 2>/dev/null || true)"
    while IFS= read -r -d '' arg; do
        [[ "${arg##*/}" == run.sh ]] || continue
        if [[ "$arg" != /* ]]; then
            [[ "$proc_dir" == /* ]] || continue
            arg="$proc_dir/$arg"
        fi
        if [[ "$(realpath -m -- "$arg")" == "$want" ]]; then return 0; fi
    done < "/proc/$pid/cmdline"
    return 1
}
stop_ours() {
    local pid waited=0
    pid="$(cat "$1/server.pid")"
    kill -TERM -- "-$pid" 2>/dev/null || kill -TERM "$pid" 2>/dev/null || true
    while ours_running "$1" && (( waited < 100 )); do sleep 0.1; waited=$((waited + 1)); done
    if ours_running "$1"; then
        kill -KILL -- "-$pid" 2>/dev/null || kill -KILL "$pid" 2>/dev/null || true
        sleep 1
    fi
    ! ours_running "$1"
}

has_models_in() {
    local m
    for m in "$1/hub/"models--* "$1/"models--*; do
        [[ -d "$m" ]] && return 0
    done
    return 1
}

uninstall_ozen() {
    local target real_home unit hub answer name marker has_marker=0 child other=0 var line
    local models_kb=0 models_gb has_unit=0 has_target=0 state
    local -a found_models=() removed=() holders=() direct=() keep_paths=()
    local models_where="" keep_path ours key value
    target="$(realpath -m -- "$home_dir")"
    real_home="$(realpath -m -- "$HOME")"
    if [[ "$target" == "/" || "$target" == "$real_home" || "$real_home" == "$target"/* ]]; then
        echo "Refusing to remove $home_dir: it is your home folder (or holds it), not an Ozen folder. Nothing was removed." >&2
        return 1
    fi
    if [[ -e "$target" && ! -d "$target" ]]; then
        echo "Refusing to remove $target: it is not a folder. Nothing was removed." >&2
        return 1
    fi
    # The cache settings are read as plain data, never run: from the file
    # setup wrote for this, or from run.sh when its value is a plain path.
    for var in HF_HUB_CACHE HUGGINGFACE_HUB_CACHE HF_HOME; do
        [[ -z "${!var:-}" ]] || continue
        value=""
        if [[ -f "$target/.cache-paths" ]]; then
            while IFS='=' read -r key ours; do
                [[ "$key" == "$var" ]] && value="$ours"
            done < "$target/.cache-paths"
        elif [[ -f "$target/run.sh" ]]; then
            line="$(grep -m1 "^export $var=" "$target/run.sh" || true)"
            line="${line#export "$var"=}"
            if [[ -n "$line" ]]; then
                if [[ "$line" =~ ^[A-Za-z0-9_./+-]+$ ]]; then
                    value="$line"
                else
                    echo "Could not read the $var setting saved in $target/run.sh safely. If you set it when you ran setup, repeat the same setting (for example $var=/your/folder bash setup.sh --uninstall) to find the models." >&2
                fi
            fi
        fi
        [[ -n "$value" ]] && printf -v "$var" '%s' "$value"
    done
    if [[ -d "$target" ]]; then
        has_target=1
        for child in "$target"/* "$target"/.[!.]*; do
            [[ -e "$child" ]] || continue
            if [[ "${child##*/}" == .ozen-install ]]; then
                continue
            elif [[ -d "$child" && "${child##*/}" == models--* ]]; then
                direct+=("$child")
            elif [[ -d "$child" ]] && has_models_in "$child"; then
                holders+=("$child")
            fi
        done
        for key in "${HF_HUB_CACHE:-}" "${HUGGINGFACE_HUB_CACHE:-}" "${HF_HOME:-}"; do
            [[ -n "$key" ]] || continue
            value="$(realpath -m -- "$key")"
            [[ "$value" == "$target"/* ]] || continue
            ours="${value#"$target"/}"
            ours="$target/${ours%%/*}"
            [[ -d "$ours" && "${ours##*/}" != models--* ]] || continue
            keep_path=0
            for child in "${holders[@]}"; do [[ "$child" == "$ours" ]] && keep_path=1; done
            (( keep_path )) && continue
            if [[ -n "$(find "$ours" -maxdepth 5 -type d -name 'models--*' -print -quit)" ]]; then holders+=("$ours"); fi
        done
        if [[ -f "$target/.ozen-install" ]]; then
            while IFS= read -r key; do
                [[ -n "$key" && "$key" != */* && "$key" != models--* && -d "$target/$key" ]] || continue
                value="$target/$key"
                keep_path=0
                for child in "${holders[@]}"; do [[ "$child" == "$value" ]] && keep_path=1; done
                (( keep_path )) || holders+=("$value")
            done < "$target/.ozen-install"
        fi
        keep_paths=("${holders[@]}" "${direct[@]}")
        for child in "$target"/* "$target"/.[!.]*; do
            [[ -e "$child" || -L "$child" ]] || continue
            [[ "${child##*/}" == .ozen-install ]] && continue
            keep_path=0
            for ours in "${keep_paths[@]}"; do [[ "$child" == "$ours" ]] && keep_path=1; done
            (( keep_path )) || other=1
        done
        if (( ${#holders[@]} == 1 && ${#direct[@]} == 0 )); then models_where="${holders[0]}"; elif (( ${#keep_paths[@]} > 0 )); then models_where="$target"; fi
        for marker in ozen_server.py run.sh pairing-code .setup-complete; do
            [[ -e "$target/$marker" ]] && has_marker=1
        done
        [[ -s "$target/.ozen-install" ]] && has_marker=1
        if (( ! has_marker )) && [[ -f "$target/setup.log" && -z "$(find "$target" -mindepth 1 ! -name setup.log -print -quit)" ]]; then
            has_marker=1
        fi
        if (( ! has_marker )); then
            echo "Refusing to remove $target: it does not look like an Ozen folder (no ozen_server.py, run.sh or pairing-code in it). Nothing was removed." >&2
            return 1
        fi
    fi
    unit="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user/ozen-server.service"
    if [[ -f "$unit" ]] && grep -q '^Description=Ozen ' "$unit"; then has_unit=1; fi
    hub="${HF_HUB_CACHE:-${HUGGINGFACE_HUB_CACHE:-${HF_HOME:+$HF_HOME/hub}}}"
    hub="${hub:-${XDG_CACHE_HOME:-$HOME/.cache}/huggingface/hub}"
    for name in models--ivrit-ai--whisper-large-v3-turbo-ct2 models--ivrit-ai--whisper-large-v3-ct2 models--mobiuslabsgmbh--faster-whisper-large-v3-turbo; do
        if [[ -d "$hub/$name" && "$(realpath -m -- "$hub/$name")" != "$target"/* ]]; then found_models+=("$hub/$name"); fi
    done
    if (( ${#found_models[@]} > 0 )); then
        models_kb="$(du -sk -- "${found_models[@]}" | awk '{ s += $1 } END { print s + 0 }')"
    fi
    models_gb="$(awk -v k="$models_kb" 'BEGIN { printf "%.1f", k / 1048576 }')"
    local holder_gb=0
    if (( ${#keep_paths[@]} > 0 )); then
        holder_gb="$(du -sk -- "${keep_paths[@]}" | awk '{ s += $1 } END { printf "%.1f", s / 1048576 }')"
    fi
    local models_left_alone=0 anything=0
    if (( ${#found_models[@]} > 0 && ! remove_models )); then models_left_alone=1; fi
    if (( has_unit )) || { (( has_target )) && { (( ${#keep_paths[@]} == 0 )) || (( other )) || (( remove_models )); }; }; then anything=1; fi
    if (( remove_models && ${#found_models[@]} > 0 )); then anything=1; fi
    if (( ! anything )); then
        echo "Ozen is not installed here ($target), so there is nothing to remove."
        if (( ${#keep_paths[@]} > 0 )); then
            echo "The speech models in $models_where were left alone ($holder_gb GB). To remove them too, run: bash setup.sh --uninstall --remove-models"
        fi
        if (( models_left_alone )); then
            echo "The speech models in $hub were left alone ($models_gb GB). To remove them too, run: bash setup.sh --uninstall --remove-models"
        fi
        return 0
    fi
    echo "This removes Ozen from this computer:"
    (( has_unit )) && echo "  - the background service (stopped, disabled, and $unit deleted)"
    if (( has_target )); then
        if (( ${#keep_paths[@]} > 0 )) && (( ! remove_models )); then
            echo "  - the folder $target, except its speech models in $models_where ($holder_gb GB, kept)"
        else
            echo "  - the folder $target (the server, its pairing code and certificate, reports a phone sent)"
        fi
    fi
    (( remove_models && ${#found_models[@]} > 0 )) && echo "  - the speech models Ozen downloaded, in $hub ($models_gb GB)"
    if (( ! assume_yes )); then
        if [[ ! -t 0 ]]; then
            echo "There is no keyboard to ask on. Run again with --yes to confirm. Nothing was removed." >&2
            return 1
        fi
        read -r -p "Remove these? Type yes to continue: " answer
        if [[ "$answer" != "yes" && "$answer" != "y" ]]; then
            echo "Nothing was removed."
            return 0
        fi
    fi
    if (( has_target && ${#keep_paths[@]} > 0 && ! remove_models )); then
        marker="$target/.ozen-install.new"
        if ! { for ours in "${keep_paths[@]}"; do printf '%s\n' "${ours##*/}"; done > "$marker" && mv -f -- "$marker" "$target/.ozen-install"; }; then
            rm -f -- "$marker" 2>/dev/null || true
            echo "Could not save the list of kept speech models in $target. Nothing was removed; make sure the folder is writable and has free space, then run the uninstall again." >&2
            return 1
        fi
    fi
    if (( has_target )) && ours_running "$target"; then
        if ! stop_ours "$target"; then
            echo "Could not stop the Ozen server that is running from $target. Nothing was removed; stop it (its launcher is process $(cat "$target/server.pid")) and run the uninstall again." >&2
            return 1
        fi
        rm -f -- "$target/server.pid"
        removed+=("the running server (stopped)")
    fi
    if (( has_unit )); then
        if ! systemctl --user disable --now ozen-server.service; then
            state="$(systemctl --user is-active ozen-server.service 2>/dev/null || true)"
            if [[ "$state" != "inactive" && "$state" != "failed" && "$state" != "unknown" ]]; then
                echo "Could not stop the Ozen service (systemd did not answer or refused). Nothing was removed; fix that, or log in to this account's session, and run the uninstall again." >&2
                return 1
            fi
        fi
        rm -f -- "$unit"
        systemctl --user daemon-reload 2>/dev/null || true
        removed+=("the background service ($unit)")
    fi
    if (( has_target )); then
        if (( ${#keep_paths[@]} > 0 )) && (( ! remove_models )); then
            for child in "$target"/* "$target"/.[!.]*; do
                [[ -e "$child" || -L "$child" ]] || continue
                keep_path=0
                for ours in "${keep_paths[@]}"; do
                    [[ "$child" == "$ours" ]] && keep_path=1
                done
                [[ "${child##*/}" == .ozen-install ]] && keep_path=1
                (( keep_path )) || rm -r -- "$child"
            done
            removed+=("the folder $target, except its speech models ($models_where)")
        else
            rm -r -- "$target"
            removed+=("the folder $target")
            if (( ${#keep_paths[@]} > 0 )); then removed+=("the speech models that were in it ($holder_gb GB freed)"); fi
        fi
    fi
    if (( remove_models && ${#found_models[@]} > 0 )); then
        rm -r -- "${found_models[@]}"
        removed+=("the speech models in $hub ($models_gb GB freed)")
    fi
    echo
    echo "Removed:"
    printf '  - %s\n' "${removed[@]}"
    echo "Left alone:"
    if (( models_left_alone )); then
        echo "  - the speech models in $hub ($models_gb GB), which other programs may use. Removing them frees $models_gb GB: run bash setup.sh --uninstall --remove-models"
    fi
    if (( ${#keep_paths[@]} > 0 )) && (( ! remove_models )); then
        echo "  - the speech models in $models_where ($holder_gb GB). Removing them frees $holder_gb GB: run bash setup.sh --uninstall --remove-models"
    fi
    echo "  - the start-at-boot setting for your account (to undo it, if nothing else needs it: sudo loginctl disable-linger \"\$USER\")"
    echo "  - any firewall rule you added yourself (this setup adds none)"
    echo "On the phone: Settings, Home computer, Delete code."
}
if (( uninstall )); then
    uninstall_ozen
    exit $?
fi

if ! python3 -c 'import venv, ensurepip' 2>/dev/null; then
    echo "Python's venv module is missing. On Ubuntu: sudo apt install python3-venv" >&2
    exit 1
fi

check_python_location() {
    "$1" -c '
import os, sys
temporary = ["/tmp", "/var/tmp", "/dev/shm", "/run/user"]
temporary.extend(os.environ[key] for key in ("TMPDIR", "TEMP", "TMP") if os.environ.get(key))
roots = tuple(os.path.realpath(folder) + "/" for folder in temporary)
for path in (getattr(sys, "_base_executable", sys.executable), sys.base_prefix):
    if os.path.abspath(path).startswith(roots) or os.path.realpath(path).startswith(roots):
        sys.exit("Python is in a temporary folder and could disappear after a restart. "
                 "Use the Python supplied by your Linux distribution, then run setup again.")
'
}
check_python_location python3

mkdir -p "$home_dir"
log="$home_dir/setup.log"
(umask 077; touch "$log")
chmod 600 "$log"
# The log gets everything except the pairing code and link, which go only to
# the terminal (descriptor 3) so the log can be sent to someone for help.
exec 3>&1
exec > >(tee -a "$log") 2>&1
on_exit() {
    local status=$?
    [[ $status == 0 ]] || echo "Setting up stopped. Please send this file to whoever gave you Ozen: $log"
}
trap on_exit EXIT
echo "== Ozen setup, $(date) =="

step() { echo; echo "Step $1: $2"; }

refuse() {
    echo >&2
    printf '%s\n' "$@" >&2
    echo >&2
    echo "Nothing was installed. The phone keeps writing captions by itself." >&2
    exit 1
}

if [[ $cpu == 0 ]]; then
    step "1 of 7" "checking the graphics card"
    gpu_name=""
    gpu_mib=0
    if line="$(nvidia-smi --query-gpu=name,memory.total --format=csv,noheader,nounits 2>/dev/null | head -n 1)" && [[ -n "$line" ]]; then
        gpu_name="${line%%,*}"
        gpu_mib="${line##*,}"
        gpu_mib="${gpu_mib//[[:space:]]/}"
        [[ "$gpu_mib" =~ ^[0-9]+$ ]] || gpu_mib=0
    fi
    if [[ -z "$gpu_name" ]]; then
        refuse "This computer has no NVIDIA graphics card that Linux can use, so it can't write captions for Ozen on a graphics card." \
            "Ozen needs an NVIDIA card with at least 6 GB of memory (for example an RTX 2060 or 3060) and its normal NVIDIA driver." \
            "If this computer does have an NVIDIA card, its driver is probably missing: install it, restart, and run this setup again." \
            "To use the processor instead (slower), run: ./setup.sh --cpu"
    fi
    gpu_gb="$(awk -v m="$gpu_mib" 'BEGIN { printf "%.1f", m / 1024 }')"
    cap_line="$(nvidia-smi --query-gpu=compute_cap --format=csv,noheader 2>/dev/null | head -n 1 || true)"
    if [[ ! "$cap_line" =~ ^[[:space:]]*([0-9]+)\.([0-9]+) ]]; then
        refuse "This computer's graphics card ($gpu_name) did not say which generation it is (its driver gave no compute capability), so setup can't tell if it is new enough for Ozen." \
            "Update the NVIDIA driver, restart, and run this setup again. To use the processor instead (slower), run: ./setup.sh --cpu"
    fi
    if (( BASH_REMATCH[1] < 7 )); then
        refuse "This computer's graphics card ($gpu_name) is too old for Ozen: it needs an NVIDIA GTX 16-series or RTX 20-series card or newer." \
            "To use the processor instead (slower), run: ./setup.sh --cpu"
    fi
    if (( gpu_mib < 5632 )); then
        refuse "This computer's graphics card ($gpu_name, $gpu_gb GB) is too small for Ozen: it needs at least 6 GB." \
            "To use the processor instead (slower), run: ./setup.sh --cpu"
    fi
    echo "Found $gpu_name with $gpu_gb GB."
    venv_gb=5
    models_gb=2
else
    step "1 of 7" "using the processor (--cpu), so the graphics card is not checked"
    venv_gb=2
    models_gb=3
fi

# The Python parts go into the install folder, the models into the Hugging
# Face cache, which can be on another disk.
cache_dir="${HF_HUB_CACHE:-${HUGGINGFACE_HUB_CACHE:-${HF_HOME:-${XDG_CACHE_HOME:-$HOME/.cache}/huggingface}}}"

existing_parent() {
    local p="$1"
    while [[ ! -d "$p" && "$p" != "/" ]]; do p="$(dirname "$p")"; done
    echo "$p"
}
df_field() { df -Pk "$(existing_parent "$1")" | awk -v f="$2" 'NR == 2 { print $f }'; }

# Finished only if the install's own Python runs and the parts import; the
# marker file alone is not trusted (the folder may have been damaged since).
install_complete() {
    [[ -x "$home_dir/venv/bin/python" ]] || return 1
    if [[ $cpu == 1 ]]; then
        "$home_dir/venv/bin/python" -c 'import faster_whisper' 2>/dev/null
    else
        "$home_dir/venv/bin/python" -c 'import faster_whisper, nvidia.cublas.lib, nvidia.cudnn.lib' 2>/dev/null
    fi
}

needed_gb=$(( venv_gb + models_gb ))
step "2 of 7" "checking free disk space"
if install_complete; then
    echo "Ozen is already installed here; only updating it."
else
    home_free_kb="$(df_field "$home_dir" 4)"
    cache_free_kb="$(df_field "$cache_dir" 4)"
    if [[ "$(df_field "$home_dir" 6)" == "$(df_field "$cache_dir" 6)" ]]; then
        if (( home_free_kb < needed_gb * 1048576 )); then
            refuse "Ozen needs about $needed_gb GB of free space for $home_dir, and there is $(awk -v k="$home_free_kb" 'BEGIN { printf "%.1f", k / 1048576 }') GB." \
                "Free some space (remove files you don't need) and run this setup again."
        fi
    else
        if (( home_free_kb < venv_gb * 1048576 )); then
            refuse "Ozen needs about $venv_gb GB of free space for $home_dir, and there is $(awk -v k="$home_free_kb" 'BEGIN { printf "%.1f", k / 1048576 }') GB." \
                "Free some space (remove files you don't need) and run this setup again."
        fi
        if (( cache_free_kb < models_gb * 1048576 )); then
            refuse "Ozen needs about $models_gb GB of free space for its speech models in $cache_dir, and there is $(awk -v k="$cache_free_kb" 'BEGIN { printf "%.1f", k / 1048576 }') GB." \
                "Free some space on that disk (or set HF_HOME to a disk with room) and run this setup again."
        fi
    fi
    echo "Enough free space for the $needed_gb GB Ozen needs."
fi

install_failed() {
    echo >&2
    echo "Installing the parts Ozen needs didn't finish. Usually the disk is full (Ozen needs about $needed_gb GB) or the internet dropped." >&2
    echo "Free some space or check the internet, then run this setup again. The phone keeps writing captions by itself. Details: $log" >&2
    exit 1
}

step "3 of 7" "installing Python parts (this downloads a few GB and can take 10-30 minutes)"
if [[ $dry == 1 ]]; then
    echo "(dry run: nothing downloaded)"
    token_python="python3"
else
    python3 -m venv "$home_dir/venv" || install_failed
    check_python_location "$home_dir/venv/bin/python"
    {
        "$home_dir/venv/bin/pip" install --quiet --upgrade pip &&
        "$home_dir/venv/bin/pip" install --progress-bar off -r "$here/requirements.txt" &&
        if [[ $cpu == 0 ]]; then
            "$home_dir/venv/bin/pip" install --progress-bar off nvidia-cublas-cu12 'nvidia-cudnn-cu12==9.*'
        fi
    } || install_failed
    touch "$home_dir/.setup-complete"
    token_python="$home_dir/venv/bin/python"
fi
cp "$here/ozen_server.py" "$here/enhance.py" "$here/try_server.py" "$here/pairing.py" "$here/lan_tls.py" "$here/link_status.py" "$here/download_models.py" "$here/wait_ready.py" "$home_dir/"
if [[ -f "$here/LICENSE" ]]; then
    cp "$here/LICENSE" "$home_dir/"
elif [[ ${here##*/} == server && -d "$here/../Sources/OzenKit" && -f "$here/../LICENSE" ]]; then
    cp "$here/../LICENSE" "$home_dir/"
fi
# What the server tells the phone it runs. Asked of git only when this file
# belongs to that repository, not to one that merely holds this folder.
release=""
if git -C "$here" ls-files --error-unmatch setup.sh >/dev/null 2>&1; then
    release="$(git -C "$here" describe --tags --always --match 'v[0-9]*' 2>/dev/null || true)"
elif [[ -s "$here/VERSION" ]]; then
    release="$(head -n 1 "$here/VERSION")"
elif [[ ! -e "$here/../.git" && "$here" =~ /ozen-v?([0-9]+\.[0-9]+\.[0-9]+)/server$ ]]; then
    release="v${BASH_REMATCH[1]}"
fi
printf '%s\n' "${release:-dev}" > "$home_dir/VERSION"

step "4 of 7" "downloading the speech model (about $models_gb GB, 2-15 minutes; each line is one model being downloaded)"
if [[ $dry == 1 ]]; then
    echo "DRY RUN: the speech model is not downloaded"
else
    "$home_dir/venv/bin/python" "$home_dir/download_models.py" || {
        echo >&2
        echo "Downloading the speech model didn't finish. Usually the disk is full (Ozen needs about $needed_gb GB) or the internet dropped." >&2
        echo "Free some space or check the internet, then run this setup again; it carries on where it stopped. The phone keeps writing captions by itself. Details: $log" >&2
        exit 1
    }
    echo "The speech model is downloaded."
fi

code_file="$home_dir/pairing-code"
if [[ ! -f "$code_file" ]] || ! LC_ALL=C grep -q '[!-~]' "$code_file"; then
    new_code=$("$token_python" -c 'import secrets; print(secrets.token_urlsafe(12))')
    if (( ${#new_code} < 16 )); then
        echo "A new pairing code needs at least 16 characters. Run setup again." >&2
        exit 1
    fi
    (umask 077; printf '%s\n' "$new_code" > "$code_file")
    unset new_code
fi
chmod 600 "$code_file"

step "5 of 7" "writing the start script"
if [[ $cpu == 1 ]]; then
    defaults="--device cpu --compute-type int8"
else
    defaults=""
fi
cache_exports=""
for var in HF_HUB_CACHE HUGGINGFACE_HUB_CACHE HF_HOME; do
    [[ -n "${!var:-}" ]] && cache_exports+="export $var=$(printf '%q' "${!var}")"$'\n'
done
(umask 077; : > "$home_dir/.cache-paths")
for var in HF_HUB_CACHE HUGGINGFACE_HUB_CACHE HF_HOME; do
    [[ -n "${!var:-}" ]] && printf '%s=%s\n' "$var" "${!var}" >> "$home_dir/.cache-paths"
done
unit_dir="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
"$token_python" "$here/start_options.py" "$home_dir/run.sh" "$unit_dir/ozen-server.service"
cat > "$home_dir/run.sh" <<RUN
#!/usr/bin/env bash
set -euo pipefail
cd "$home_dir"
${cache_exports}if [[ $cpu == 0 ]]; then
    export LD_LIBRARY_PATH="\$(venv/bin/python -c 'import nvidia.cublas.lib, nvidia.cudnn.lib; print(list(nvidia.cublas.lib.__path__)[0] + ":" + list(nvidia.cudnn.lib.__path__)[0])'):\${LD_LIBRARY_PATH:-}"
fi
if [[ ! -f pairing-code ]]; then
    echo "Ozen server not started: pairing-code is missing. Run setup again to make a new code." >&2
    exit 2
fi
if ! LC_ALL=C grep -q '[!-~]' pairing-code; then
    echo "Ozen server not started: pairing-code is empty. Delete it and run setup again to make a new code." >&2
    exit 2
fi
export OZEN_TOKEN="\$(cat pairing-code)"
delay=5
while true; do
    status=0
    started=\$(date +%s)
    venv/bin/python ozen_server.py $defaults @options.txt "\$@" || status=\$?
    case \$status in
        0|2|126|127|129|130|143) exit \$status ;;
    esac
    if (( \$(date +%s) - started >= 600 )); then delay=5; fi
    if [[ -f server.err ]] && (( \$(wc -c < server.err) > 5000000 )); then
        if cp server.err server.err.1; then : > server.err; fi
    fi
    case \$status in
        5) echo "Ozen server stopped: another program is using its port; starting it again" >&2 ;;
        3|4) echo "Ozen server stopped: the graphics card failed or could not load the models; starting it again" >&2 ;;
        *) echo "Ozen server stopped unexpectedly (exit status \$status); starting it again" >&2 ;;
    esac
    sleep \$delay
    delay=\$(( delay < 150 ? delay * 2 : 300 ))
done
RUN
chmod 700 "$home_dir/run.sh"

step "6 of 7" "finishing"
# systemd reads quotes, backslashes and % in a command line.
unit_quote() {
    local v="$1"
    v="${v//\\/\\\\}"
    v="${v//\"/\\\"}"
    v="${v//%/%%}"
    printf '"%s"' "$v"
}
if [[ $service == 1 ]]; then
    mkdir -p "$unit_dir"
    cat > "$unit_dir/ozen-server.service" <<UNIT
[Unit]
Description=Ozen server (live captions for the phone)
After=network-online.target
Wants=network-online.target

[Service]
ExecStart=$(unit_quote "$home_dir/run.sh")
Restart=always
RestartSec=5

[Install]
WantedBy=default.target
UNIT
    echo "Wrote $unit_dir/ozen-server.service"
    if [[ $dry == 1 ]]; then
        echo "(dry run: the service is not started)"
    else
        if ! loginctl enable-linger "$USER"; then
            echo "Could not turn on start-at-boot for $USER (loginctl enable-linger). Ask the computer's administrator, then run this setup again with --service." >&2
            exit 1
        fi
        systemctl --user daemon-reload
        systemctl --user enable ozen-server.service
        if ours_running "$home_dir"; then
            echo "Stopping the server an earlier setup started by hand, so the service can take its place."
            if ! stop_ours "$home_dir"; then
                echo "Could not stop the earlier server (process $(cat "$home_dir/server.pid")). Stop it, then run this setup again." >&2
                exit 1
            fi
            rm -f "$home_dir/server.pid"
        fi
        systemctl --user restart ozen-server.service
        echo "The server now starts when the computer starts and restarts itself if it stops."
        echo "Look at it:    systemctl --user status ozen-server   (log: journalctl --user -u ozen-server)"
    fi
fi

show_log_tails() {
    tail -n 15 "$1/server.log" >&2 || true
    if [[ -s "$1/server.err" ]]; then
        echo "The last lines of server.err:" >&2
        tail -n 15 "$1/server.err" >&2 || true
    fi
}

step "7 of 7" "starting the server and waiting until it answers (the first start loads the speech model, up to 5 minutes)"
if [[ $dry == 1 ]]; then
    echo "DRY RUN: the server is not started and not waited for"
else
    ready() { "$home_dir/venv/bin/python" "$home_dir/wait_ready.py" "$code_file" 8765 "$1"; }
    if [[ $service == 0 ]]; then
        if ours_running "$home_dir"; then
            echo "Stopping the server this setup started earlier, to start it again with the new settings."
            if ! stop_ours "$home_dir"; then
                echo "Could not stop the earlier server (process $(cat "$home_dir/server.pid")). Stop it, then run this setup again." >&2
                exit 1
            fi
        elif ready 3 >/dev/null 2>&1; then
            unit_file="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user/ozen-server.service"
            if [[ -f "$unit_file" ]] && grep -q '^Description=Ozen ' "$unit_file" &&
                [[ "$(systemctl --user is-active ozen-server.service 2>/dev/null || true)" == active ]]; then
                echo "The background service (ozen-server) is what answers on port 8765, and this setup was run without --service, so it was left running and not updated." >&2
                echo "To update it, run this setup again with --service." >&2
                exit 1
            fi
            echo "Something else is already answering on port 8765, a server this setup did not start (or an older one), so it was left running and this install was not started." >&2
            echo "Stop that server, then run this setup again." >&2
            exit 1
        fi
        (umask 077; touch "$home_dir/server.log" "$home_dir/server.err")
        setsid nohup "$home_dir/run.sh" --log-file "$home_dir/server.log" >> "$home_dir/server.err" 2>&1 < /dev/null &
        echo "$!" > "$home_dir/server.pid"
    fi
    if ready 300; then
        echo "The server answers: captions from this computer work."
    else
        echo >&2
        echo "The server did not answer within 5 minutes, so captions from this computer are not working yet." >&2
        echo "The last lines of its log:" >&2
        if [[ $service == 1 ]]; then
            journalctl --user -u ozen-server -n 15 --no-pager >&2 || true
        else
            show_log_tails "$home_dir"
        fi
        echo >&2
        echo "Run this setup again, or send these lines and the setup log to whoever gave you Ozen. Setup log: $log" >&2
        exit 1
    fi
fi

echo
echo "Set up in $home_dir"
if [[ $service == 1 ]]; then
    echo "Start it:      systemctl --user start ozen-server (already started by this setup)"
else
    echo "Start it:      $home_dir/run.sh   (or run this setup again with --service to start it at boot)"
fi
echo "Setup log:     $log (send it if anything went wrong)"
if [[ $dry == 0 ]]; then
    "$home_dir/venv/bin/python" "$home_dir/pairing.py" --code-file "$code_file" --out "$home_dir/pairing.html" --no-open >&3 2>&1 || true
fi
echo "Pairing code:  $(cat "$code_file")" >&3
echo "(the phone needs this code: Settings, Transcription engine, Home computer)" >&3
