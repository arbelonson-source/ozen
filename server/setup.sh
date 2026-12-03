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
uninstall_ozen() {
    local target real_home unit hub answer name marker has_marker=0
    local models_kb=0 models_gb
    local -a found_models=() removed=()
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
    if [[ -d "$target" ]]; then
        for marker in ozen_server.py run.sh pairing-code .setup-complete; do
            [[ -e "$target/$marker" ]] && has_marker=1
        done
        if (( ! has_marker )); then
            echo "Refusing to remove $target: it does not look like an Ozen folder (no ozen_server.py, run.sh or pairing-code in it). Nothing was removed." >&2
            return 1
        fi
    fi
    unit="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user/ozen-server.service"
    local has_unit=0
    if [[ -f "$unit" ]] && grep -q '^Description=Ozen ' "$unit"; then has_unit=1; fi
    hub="${HF_HUB_CACHE:-${HUGGINGFACE_HUB_CACHE:-${HF_HOME:+$HF_HOME/hub}}}"
    hub="${hub:-${XDG_CACHE_HOME:-$HOME/.cache}/huggingface/hub}"
    for name in models--ivrit-ai--whisper-large-v3-turbo-ct2 models--ivrit-ai--whisper-large-v3-ct2 models--mobiuslabsgmbh--faster-whisper-large-v3-turbo; do
        [[ -d "$hub/$name" ]] && found_models+=("$hub/$name")
    done
    if (( ${#found_models[@]} > 0 )); then
        models_kb="$(du -sk -- "${found_models[@]}" | awk '{ s += $1 } END { print s + 0 }')"
    fi
    models_gb="$(awk -v k="$models_kb" 'BEGIN { printf "%.1f", k / 1048576 }')"
    local models_left_alone=0
    if (( ${#found_models[@]} > 0 && ! remove_models )); then models_left_alone=1; fi
    local anything=0
    (( has_unit )) || [[ -d "$target" ]] && anything=1
    (( remove_models && ${#found_models[@]} > 0 )) && anything=1
    if (( ! anything )); then
        echo "Ozen is not installed here ($target), so there is nothing to remove."
        if (( models_left_alone )); then
            echo "The speech models in $hub were left alone ($models_gb GB). To remove them too, run: bash setup.sh --uninstall --remove-models"
        fi
        return 0
    fi
    echo "This removes Ozen from this computer:"
    (( has_unit )) && echo "  - the background service (stopped, disabled, and $unit deleted)"
    [[ -d "$target" ]] && echo "  - the folder $target (the server, its pairing code and certificate, reports a phone sent)"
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
    if (( has_unit )); then
        if [[ "${OZEN_SETUP_DRY_RUN:-0}" != 1 ]]; then
            systemctl --user disable --now ozen-server.service 2>/dev/null || true
        fi
        rm -f -- "$unit"
        if [[ "${OZEN_SETUP_DRY_RUN:-0}" != 1 ]]; then
            systemctl --user daemon-reload 2>/dev/null || true
        fi
        removed+=("the background service ($unit)")
    fi
    if [[ -d "$target" ]]; then
        rm -r -- "$target"
        removed+=("the folder $target")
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
    step "1 of 5" "checking the graphics card"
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
    step "1 of 5" "using the processor (--cpu), so the graphics card is not checked"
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
step "2 of 5" "checking free disk space"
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

step "3 of 5" "installing Python parts (this downloads a few GB and can take 10-30 minutes)"
if [[ $dry == 1 ]]; then
    echo "(dry run: nothing downloaded)"
    token_python="python3"
else
    python3 -m venv "$home_dir/venv" || install_failed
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
cp "$here/ozen_server.py" "$here/try_server.py" "$here/pairing.py" "$here/lan_tls.py" "$here/link_status.py" "$home_dir/"

code_file="$home_dir/pairing-code"
if [[ ! -s "$code_file" ]]; then
    (umask 077; "$token_python" -c 'import secrets; print(secrets.token_urlsafe(12))' > "$code_file")
fi
chmod 600 "$code_file"

step "4 of 5" "writing the start script"
if [[ $cpu == 1 ]]; then
    defaults="--device cpu --compute-type int8"
else
    defaults=""
fi
cache_exports=""
for var in HF_HUB_CACHE HUGGINGFACE_HUB_CACHE HF_HOME; do
    [[ -n "${!var:-}" ]] && cache_exports+="export $var=$(printf '%q' "${!var}")"$'\n'
done
cat > "$home_dir/run.sh" <<RUN
#!/usr/bin/env bash
set -euo pipefail
cd "$home_dir"
${cache_exports}if [[ $cpu == 0 ]]; then
    export LD_LIBRARY_PATH="\$(venv/bin/python -c 'import nvidia.cublas.lib, nvidia.cudnn.lib; print(list(nvidia.cublas.lib.__path__)[0] + ":" + list(nvidia.cudnn.lib.__path__)[0])'):\${LD_LIBRARY_PATH:-}"
fi
export OZEN_TOKEN="\$(cat pairing-code)"
while true; do
    status=0
    venv/bin/python ozen_server.py $defaults "\$@" || status=\$?
    [[ \$status == 3 || \$status == 4 ]] || exit \$status
    echo "Ozen server stopped: the graphics card failed or could not load the models; starting it again" >&2
    sleep 5
done
RUN
chmod 700 "$home_dir/run.sh"

step "5 of 5" "finishing"
# systemd reads quotes, backslashes and % in a command line.
unit_quote() {
    local v="$1"
    v="${v//\\/\\\\}"
    v="${v//\"/\\\"}"
    v="${v//%/%%}"
    printf '"%s"' "$v"
}
if [[ $service == 1 ]]; then
    unit_dir="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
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
        systemctl --user restart ozen-server.service
        echo "The server now starts when the computer starts and restarts itself if it stops."
        echo "Look at it:    systemctl --user status ozen-server   (log: journalctl --user -u ozen-server)"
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
echo "Pairing code:  $(cat "$code_file")" >&3
echo "(the phone needs this code: Settings, Transcription engine, Home computer)" >&3
if [[ $dry == 0 ]]; then
    "$home_dir/venv/bin/python" "$home_dir/pairing.py" --code-file "$code_file" --out "$home_dir/pairing.html" --no-open >&3 || true
fi
