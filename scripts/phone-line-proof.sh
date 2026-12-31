#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
prefix="ozen-line-$$-$RANDOM"
img="$prefix-lab:local"
kam=ghcr.io/kamailio/kamailio:6.0.9-bullseye
remove_kam=false
cleanup() {
    for role in kclient kam home company router; do
        docker rm -f "$prefix-$role" >/dev/null 2>&1 || true
    done
    for side in inside outside; do
        docker network rm "$prefix-$side" >/dev/null 2>&1 || true
    done
    docker image rm "$img" >/dev/null 2>&1 || true
    if $remove_kam; then docker image rm "$kam" >/dev/null; fi
}
trap cleanup EXIT
if [ "${1:-}" != regressions ] && ! docker image inspect "$kam" >/dev/null 2>&1; then
    docker pull "$kam"
    remove_kam=true
fi
docker build -t "$img" - <<'EOF'
FROM ubuntu:24.04
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends asterisk python3 iproute2 iptables conntrack kamailio dnsmasq-base openssl ca-certificates
EOF
docker network create --internal --subnet 172.29.91.0/24 $prefix-inside
docker network create --internal --subnet 172.29.92.0/24 $prefix-outside
run() {
 docker run --name $prefix-$1 --pull never --sysctl net.netfilter.nf_conntrack_udp_timeout_stream=60 --sysctl net.netfilter.nf_conntrack_udp_timeout=60 --cap-add NET_ADMIN --network $prefix-$2 --ip $3 -d "$img" sleep 10800
}
run router inside 172.29.91.2
docker network connect --ip 172.29.92.2 $prefix-outside $prefix-router
run home inside 172.29.91.3
run company outside 172.29.92.3
docker exec $prefix-home ip route replace default via 172.29.91.2
docker exec $prefix-router sh -ec '
iptables -t nat -A POSTROUTING -s 172.29.91.0/24 -j MASQUERADE
iptables -P FORWARD DROP
iptables -A FORWARD -s 172.29.91.0/24 -j ACCEPT
iptables -A FORWARD -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT
cat /proc/sys/net/ipv4/ip_forward'
d() { docker exec "$prefix-$1" sh -ec "$2"; }
p() { docker exec -u nobody $prefix-company asterisk -C /tmp/provider/asterisk.conf -rx "$*"; }
provider() { docker exec -d -u nobody $prefix-company sh -c 'asterisk -fn -C /tmp/provider/asterisk.conf >/tmp/astlog 2>&1'; }
calls() { p channel originate PJSIP/alice extension "$1@proof"; }
report() { d home 'tail -6 /tmp/home-log'; }
files() {
    tar -cf - -C "$PWD/server" phone_line.py asterisk_guard.py \
        -C "$PWD/scripts/phone-line-proof" home.py company.py matrix.py compare.py peer.py \
        -C "$PWD/scripts/model-release/clips" 00.wav
}
source scripts/phone-line-proof/regress.sh
regressions
fresh
docker exec -d -u nobody -w /tmp "$prefix-company" sh -c 'timeout 500 python3 -u matrix.py company >/tmp/results 2>&1'
sleep 2
docker exec -u nobody -w /tmp "$prefix-home" timeout 480 python3 -u matrix.py home
docker exec "$prefix-company" cat /tmp/results
docker exec "$prefix-company" grep -q 'wrong password attempts 2' /tmp/results
if [ "${1:-}" = regressions ]; then exit 0; fi
contact() {
    for i in $(seq 1 85); do
        if p pjsip show contacts | grep -q "alice@$1:"; then return; fi
        sleep 2
    done
    report; exit 1
}
docker exec -u nobody -e HOME=/tmp/test -w /tmp $prefix-company python3 company.py
provider
sleep 2
docker exec -d -u nobody -e HOME=/tmp/test -w /tmp $prefix-home sh -c 'python3 home.py 172.29.92.3 >/tmp/home-log 2>&1'
contact 172.29.92.2
sleep 2
d home 'echo 25 >/tmp/delay'
calls 1
sleep 3
p channel request hangup all
sleep 2
report
d home 'grep -q "^end 0 " /tmp/home-log && ! grep -q "^answer " /tmp/home-log'
calls 1
sleep 36
report
d home 'echo 0.5 >/tmp/delay; grep -q "^answer " /tmp/home-log'
docker exec $prefix-home python3 /tmp/compare.py
docker create --pull never --name "$prefix-kam" --network "$prefix-outside" --ip 172.29.92.4 --entrypoint kamailio "$kam" -DD -E -f /tmp/line.cfg
docker cp scripts/phone-line-proof/kamailio.cfg "$prefix-kam:/tmp/line.cfg"
docker start "$prefix-kam"
docker run --name $prefix-kclient --network $prefix-inside --ip 172.29.91.6 --cap-add NET_ADMIN --pull never -d $img sleep 3600
docker exec $prefix-kclient ip route replace default via 172.29.91.2
docker exec $prefix-kclient sh -ec 'mkdir -p /tmp/test; chown nobody /tmp/test'
docker exec $prefix-home tar -cf - -C /tmp phone_line.py asterisk_guard.py home.py |docker exec -i $prefix-kclient tar xf - -C /tmp
docker exec -d -w /tmp -u nobody -e HOME=/tmp/test $prefix-kclient sh -c 'python3 home.py 172.29.92.4 >/tmp/klog 2>&1'
sleep 4
docker exec $prefix-kclient cat /tmp/klog
docker exec -u nobody $prefix-company asterisk -C /tmp/provider/asterisk.conf -rx 'channel originate PJSIP/alice/sip:alice@172.29.92.4 extension 1@proof'
sleep 4
docker exec $prefix-kclient cat /tmp/klog
sleep 10
d kclient 'grep "^registered True" /tmp/klog; grep "^ring line" /tmp/klog; grep "^end [1-9]" /tmp/klog'
successful_call() {
    local count
    count=$(d home 'grep -c "^end " /tmp/home-log')
    calls 1
    sleep 12
    report
    test "$(d home 'grep -c "^end " /tmp/home-log')" -gt "$count"
    d home 'tail -1 /tmp/home-log | grep -E "^end [1-9]"'
}
echo 'Testing loss for 90 seconds'
d router 'iptables -I FORWARD -j DROP'
sleep 90
d router 'iptables -D FORWARD -j DROP'
sleep 30
report
contact 172.29.92.2
successful_call
report
echo 'Changing outside address'
d router 'ip addr add 172.29.92.5/24 dev eth1
iptables -t nat -I POSTROUTING -s 172.29.91.0/24 -j SNAT --to-source 172.29.92.5
conntrack -D -s 172.29.91.3 || true'
contact 172.29.92.5
successful_call
report
echo 'Restarting company'
p core stop now
sleep 6
provider
sleep 5
contact 172.29.92.5
successful_call
report
echo 'Twenty minutes, session refresh every 90 seconds or less'
d home 'mv /tmp/received /tmp/before-long-call'
calls 2
sleep 1195
p core show channels concise | grep 'PJSIP/alice'
sleep 20
report
docker exec "$prefix-home" python3 /tmp/compare.py
