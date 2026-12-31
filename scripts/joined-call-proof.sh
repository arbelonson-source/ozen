#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
[[ $(hostname -s) == builder-48gb ]]
prefix="ozen-line-joined-$(cat /proc/sys/kernel/random/uuid)"
image="$prefix:local"
cleanup() {
    local result=$?
    if [[ -n ${container:-} ]]; then docker rm -f "$container" >/dev/null || result=1; fi
    if [[ -n ${network:-} ]]; then docker network rm "$network" >/dev/null || result=1; fi
    if docker image inspect "$image" >/dev/null 2>&1; then docker image rm "$image" >/dev/null || result=1; fi
    exit "$result"
}
trap cleanup EXIT
docker build -q -t "$image" - <<'EOF'
FROM ubuntu:24.04
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends asterisk python3 iproute2 iptables conntrack kamailio dnsmasq-base openssl ca-certificates
RUN apt-get update && apt-get install -y --no-install-recommends python3-pip libgomp1 && python3 -m pip install --break-system-packages --no-cache-dir 'websockets>=14,<18' 'h2>=4.3,<5' 'cryptography>=42' 'numpy<3' faster-whisper==1.2.1
WORKDIR /tmp
EOF
network=$(docker network create --internal --subnet 172.29.95.0/24 "$prefix")
container=$(docker create --name "$prefix" --pull never --network "$prefix" --ip 172.29.95.3 \
    --add-host company.test:172.29.95.3 --add-host push.test:127.0.0.1 \
    --sysctl net.ipv4.ip_unprivileged_port_start=0 --cpus 4 "$image" sleep 900)
docker start "$container" >/dev/null
tar -cf - -C "$PWD/server" ozen_server.py calls.py call-page.html home_calls.py call_push.py phone_line.py asterisk_guard.py link_status.py line_check.py lan_tls.py enhance.py test_call_push.py \
    -C "$PWD/scripts/phone-line-proof" matrix.py joined.py -C "$PWD/scripts/model-release/clips" 00.wav 01.wav | docker exec -i "$prefix" tar xf - -C /tmp
docker exec "$prefix" sh -ec '
mkdir -p /tmp/home /tmp/model
chown nobody /tmp/home
openssl req -x509 -nodes -newkey rsa:2048 -days 1 -subj /CN=company.test -addext subjectAltName=DNS:company.test,DNS:push.test -keyout /tmp/key -out /tmp/cert 2>/dev/null
chown nobody /tmp/key
dnsmasq --no-resolv --address=/company.test/172.29.95.3
echo nameserver 127.0.0.1 >/etc/resolv.conf
cat /tmp/cert >> /etc/ssl/certs/ca-certificates.crt'
model=("$HOME"/.cache/huggingface/hub/models--Systran--faster-whisper-small/snapshots/*)
tar -chf - -C "${model[0]}" model.bin tokenizer.json config.json vocabulary.txt | docker exec -i "$prefix" tar xf - -C /tmp/model
docker exec -u nobody -w /tmp -e HOME=/tmp/home -e HF_HUB_OFFLINE=1 -e OMP_NUM_THREADS=3 "$prefix" timeout 600 python3 -u joined.py
