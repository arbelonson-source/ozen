from pathlib import Path
from phone_line import PhoneLine, configuration, downsample

line = PhoneLine(("172.29.92.2", 5060), "alice", "172.29.92.2", "fixture", None)
line.agi_port = line.audio_port = 1
root = Path("/tmp/provider")
root.mkdir(mode=0o700)
configuration(root, line)
with (root / "modules.conf").open("a") as f:
    for name in "res_pjsip_registrar res_clioriginate app_playback format_sln".split():
        f.write(f"load => {name}.so\n")
(root / "pjsip.conf").write_text("""[wire]
type=transport
protocol=udp
bind=172.29.92.3:5060
[alice]
type=aor
max_contacts=1
remove_existing=yes
[alice]
type=endpoint
context=reject
transport=wire
auth=login
aors=alice
direct_media=no
rtp_symmetric=yes
force_rport=yes
rewrite_contact=yes
timers=always
timers_sess_expires=90
timers_min_se=90
disallow=all
allow=ulaw
[login]
type=auth
auth_type=userpass
username=alice
password=fixture
[match]
type=identify
match=172.29.92.0/24
endpoint=alice
""")
(root / "extensions.conf").write_text("""[proof]
exten => 1,1,Playback(/tmp/speech)
 same => n,Hangup()
exten => 2,1,Wait(1200)
 same => n,Playback(/tmp/speech)
 same => n,Hangup()
""")
import wave

with wave.open("/tmp/00.wav") as f:
    assert f.getframerate() == 16000
    raw = f.readframes(f.getnframes())
Path("/tmp/speech.sln").write_bytes(
    b"".join(downsample(raw[i : i + 640]) for i in range(0, len(raw) - 639, 640))
)
