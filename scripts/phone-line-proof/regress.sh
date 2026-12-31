fresh() {
    docker rm -f "$prefix-home" "$prefix-company" >/dev/null
    run home inside 172.29.91.3 >/dev/null
    run company outside 172.29.92.3 >/dev/null
    d home 'ip route replace default via 172.29.91.2'
    for role in home company; do
        files | docker exec -i "$prefix-$role" tar xf - -C /tmp
        d "$role" 'mkdir /tmp/test; chown nobody /tmp/test'
    done
}
start_home() {
    docker exec -d -u nobody -e HOME=/tmp/test -w /tmp "$prefix-home" sh -c \
        "timeout 300 python3 -u home.py 172.29.92.3 $* >/tmp/home-log 2>&1"
}
start_company() {
    docker exec -u nobody -w /tmp "$prefix-company" python3 company.py "$@"
    provider
    for i in $(seq 1 15); do
        if p core waitfullybooted >/dev/null 2>&1; then return; fi
        sleep 1
    done
    exit 1
}
ready() {
    for i in $(seq 1 25); do
        if d home 'grep -qs "^registered True" /tmp/home-log'; then return; fi
        sleep 1
    done
    report; exit 1
}
finish() {
    fresh
    start_company
    start_home "$1"
    ready
    calls 2
    sleep 2
    report
    d home 'grep -q "^answer " /tmp/home-log'
    sleep 3
    channels=$(p core show channels)
    echo "$channels"
    grep -q '^0 active channels' <<< "$channels"
}
encrypted() {
    fresh
    d company "openssl req -x509 -nodes -newkey rsa:2048 -days 1 -subj /CN=$1 -addext subjectAltName=DNS:$1 -keyout /tmp/company.key -out /tmp/company.pem 2>/dev/null
    chown nobody /tmp/company.key
    dnsmasq --no-resolv --address=/company.test/172.29.92.3"
    d company 'cat /tmp/company.pem' | docker exec -i "$prefix-home" sh -c 'cat >>/etc/ssl/certs/ca-certificates.crt'
    d home 'echo nameserver 172.29.92.3 >/etc/resolv.conf'
    start_company ulaw tls
}
speech() {
    ready
    calls 1
    sleep 10
    report
    docker exec "$prefix-home" python3 /tmp/compare.py
}
codec() {
    fresh
    start_company "$1"
    p pjsip set logger on
    start_home
    speech
    d company 'grep m=audio /tmp/astlog'
    d company "grep -Eq 'RTP/AVP $2 101[[:space:]]*$' /tmp/astlog"
}
outage() {
    encrypted company.test
    if [ "$1" = middle ]; then
        start_home tls
        ready
        p core stop now
    else
        p core stop now
        sleep 2
        start_home tls
    fi
    sleep 20
    report
    provider
    for i in $(seq 1 65); do
        if p pjsip show contacts 2>/dev/null | grep -q 'alice@172.29.92.2:'; then break; fi
        sleep 2
    done
    report
    d home '! grep -q "one hour" /tmp/home-log'
    speech
}
no_options() {
    fresh
    start_company
    start_home
    ready
    calls 2
    d company 'iptables -I INPUT -p udp --dport 5060 -m string --algo bm --from 28 --to 38 --string OPTIONS -j DROP'
    sleep 68
    d company 'iptables -nvL INPUT | grep OPTIONS | grep -E "^[[:space:]]*[1-9]"'
    report
    p core show channels concise | grep PJSIP/alice
    d home 'grep -q "^answer " /tmp/home-log && ! grep -q "^end " /tmp/home-log'
    p channel request hangup all
}
peer() {
    fresh
    docker exec -d -w /tmp -u nobody "$prefix-company" sh -c "python3 -u peer.py $1 >/tmp/peer 2>&1"
    sleep 1
    start_home "$1"
    ready
    sleep "$2"
    report
    d company 'cat /tmp/peer'
}
ignore() {
    peer ignore 11
    docker exec "$prefix-home" python3 /tmp/compare.py
    d company 'grep -Eq "RTP/AVP 8 101[[:space:]]*$" /tmp/peer'
}
wrong() {
    fresh
    start_company
    start_home wrong
    sleep 10
    report
    d home 'grep -q "one hour" /tmp/home-log; test -f /tmp/test/.ozen-calls/retry-*
    test "$(grep -c "Fatal response" /tmp/test/.ozen-calls/asterisk.log)" -eq 2
    ! grep -q incorrect /tmp/test/.ozen-calls/asterisk.log'
}
regressions() {
    for mode in hangup stop crash; do
        echo "End call on $mode"
        finish "$mode"
    done
    orphan
    encrypted company.test
    start_home tls
    speech
    encrypted wrong.test
    start_home tls
    sleep 20
    report
    d home 'grep -Eq "^registered False|Sign-in timed out" /tmp/home-log && ! grep -Eq "registered True|one hour" /tmp/home-log'
    codec alaw,ulaw 8
    codec ulaw,g722,alaw 9
    ignore
    wrong
    outage start
    outage middle
    no_options
    peer symbols 3
    d home 'grep -q "^answer " /tmp/home-log'
    for pair in busy:486 declined:603 no_answer:480 unavailable:503; do
        peer "${pair%:*}" 3
        d company "grep -q '^SIP/2.0 ${pair#*:}' /tmp/peer"
    done
    peer filter 11
    docker exec "$prefix-home" python3 /tmp/compare.py filter
}
orphan() {
    fresh
    start_company
    start_home orphan
    ready
    sleep 1
    old=$(d home 'cat /tmp/test/.ozen-calls/asterisk.json')
    d home 'ss -uln | grep 15060; mv /tmp/home-log /tmp/orphan'
    start_home
    ready
    test "$old" != "$(d home 'cat /tmp/test/.ozen-calls/asterisk.json')"
    speech
}
