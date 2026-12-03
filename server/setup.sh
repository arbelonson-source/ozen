#!/usr/bin/env bash
set -euo pipefail

# OZEN_SETUP_DRY_RUN=1 runs the checks and writes the files, but downloads
# nothing and starts nothing (used by the tests).
here="$(cd "$(dirname "$0")" && pwd)"
home_dir="${OZEN_HOME:-$HOME/ozen-server}"
dry="${OZEN_SETUP_DRY_RUN:-0}"
cpu=0
service=0
for arg in "$@"; do
    case "$arg" in
        --cpu) cpu=1 ;;
        --service) service=1 ;;
        *) echo "Unknown option: $arg (use --cpu and/or --service)" >&2; exit 2 ;;
    esac
done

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
cp "$here/ozen_server.py" "$here/try_server.py" "$here/pairing.py" "$here/lan_tls.py" "$here/link_status.py" "$here/download_models.py" "$here/wait_ready.py" "$home_dir/"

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
if [[ ! -s "$code_file" ]]; then
    (umask 077; "$token_python" -c 'import secrets; print(secrets.token_urlsafe(12))' > "$code_file")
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

step "7 of 7" "starting the server and waiting until it answers (the first start loads the speech model, up to 5 minutes)"
if [[ $dry == 1 ]]; then
    echo "DRY RUN: the server is not started and not waited for"
else
    ready() { "$home_dir/venv/bin/python" "$home_dir/wait_ready.py" "$code_file" 8765 "$1"; }
    if [[ $service == 0 ]]; then
        if ready 3 >/dev/null 2>&1; then
            echo "A server was already answering here, so it was left running."
        else
            (umask 077; touch "$home_dir/server.log")
            setsid nohup "$home_dir/run.sh" >> "$home_dir/server.log" 2>&1 < /dev/null &
        fi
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
            tail -n 15 "$home_dir/server.log" >&2 || true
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
echo "Pairing code:  $(cat "$code_file")" >&3
echo "(the phone needs this code: Settings, Transcription engine, Home computer)" >&3
if [[ $dry == 0 ]]; then
    "$home_dir/venv/bin/python" "$home_dir/pairing.py" --code-file "$code_file" --out "$home_dir/pairing.html" --no-open >&3 || true
fi
