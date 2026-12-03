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
exec > >(tee -a "$log") 2>&1
echo "== Ozen setup, $(date) =="

step() { echo; echo "Step $1: $2"; }

refuse() {
    echo >&2
    printf '%s\n' "$@" >&2
    echo >&2
    echo "Nothing was installed. The phone keeps writing captions by itself." >&2
    exit 1
}

accurate=0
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
    if [[ "$cap_line" =~ ^[[:space:]]*([0-9]+)\.([0-9]+) ]] && (( BASH_REMATCH[1] < 7 )); then
        refuse "This computer's graphics card ($gpu_name) is too old for Ozen: it needs an NVIDIA GTX 16-series or RTX 20-series card or newer." \
            "To use the processor instead (slower), run: ./setup.sh --cpu"
    fi
    if (( gpu_mib < 5632 )); then
        refuse "This computer's graphics card ($gpu_name, $gpu_gb GB) is too small for Ozen: it needs at least 6 GB." \
            "To use the processor instead (slower), run: ./setup.sh --cpu"
    fi
    (( gpu_mib >= 7680 )) && accurate=1
    echo "Found $gpu_name with $gpu_gb GB."
    needed_gb=$(( accurate ? 12 : 7 ))
else
    step "1 of 5" "using the processor (--cpu), so the graphics card is not checked"
    needed_gb=5
fi

step "2 of 5" "checking free disk space"
if [[ ! -d "$home_dir/venv" ]]; then
    free_kb="$(df -Pk "$home_dir" | awk 'NR == 2 { print $4 }')"
    free_gb="$(awk -v k="$free_kb" 'BEGIN { printf "%.1f", k / 1048576 }')"
    if (( free_kb < needed_gb * 1048576 )); then
        refuse "Ozen needs about $needed_gb GB of free space for $home_dir, and there is $free_gb GB." \
            "Free some space (remove files you don't need) and run this setup again."
    fi
    echo "$free_gb GB free, Ozen needs about $needed_gb GB."
else
    echo "Ozen is already installed here; only updating it."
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
        "$home_dir/venv/bin/pip" install --quiet -r "$here/requirements.txt" &&
        if [[ $cpu == 0 ]]; then
            "$home_dir/venv/bin/pip" install --quiet nvidia-cublas-cu12 'nvidia-cudnn-cu12==9.*'
        fi
    } || install_failed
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
cat > "$home_dir/run.sh" <<RUN
#!/usr/bin/env bash
set -euo pipefail
cd "$home_dir"
if [[ $cpu == 0 ]]; then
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
if [[ $service == 1 ]]; then
    unit_dir="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
    mkdir -p "$unit_dir"
    cat > "$unit_dir/ozen-server.service" <<UNIT
[Unit]
Description=Ozen server (live captions for the phone)
After=network-online.target
Wants=network-online.target

[Service]
ExecStart=$home_dir/run.sh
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
echo "Pairing code:  $(cat "$code_file")"
echo "(the phone needs this code: Settings, Transcription engine, Home computer)"
echo "Setup log:     $log"
if [[ $dry == 0 ]]; then
    "$home_dir/venv/bin/python" "$home_dir/pairing.py" --code-file "$code_file" --out "$home_dir/pairing.html" --no-open || true
fi
