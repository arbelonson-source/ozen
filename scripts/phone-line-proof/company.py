import audioop
import sys
from pathlib import Path
from phone_line import PhoneLine, configuration

codec = sys.argv[1] if len(sys.argv) > 1 else "ulaw"
tls = "tls" in sys.argv
wire = """protocol=tls
bind=172.29.92.3:5061
method=tlsv1_2
cert_file=/tmp/company.pem
priv_key_file=/tmp/company.key""" if tls else "protocol=udp\nbind=172.29.92.3:5060"
line = PhoneLine(("172.29.92.2", 5060), "alice", "172.29.92.2", "fixture", None)
line.agi_port = line.audio_port = 1
root = Path("/tmp/provider")
root.mkdir(mode=0o700)
configuration(root, line)
with (root / "modules.conf").open("a") as f:
    for name in "res_pjsip_registrar res_clioriginate app_playback format_sln format_pcm res_pjsip_logger".split():
        f.write(f"load => {name}.so\n")
(root / "pjsip.conf").write_text(f"""[wire]
type=transport
{wire}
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
allow={codec}
media_encryption={"sdes" if tls else "no"}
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
    audioop.ratecv(raw, 2, 1, 16000, 8000, None)[0]
)
if codec.startswith("alaw"):
    sound = Path("/tmp/speech.sln")
    sound.with_suffix(".alaw").write_bytes(audioop.lin2alaw(sound.read_bytes(), 2))
    sound.unlink()
