import base64
import contextlib
import datetime
import hashlib
import logging
import os
import ssl
import tempfile

from cryptography import x509
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec
from cryptography.x509.oid import NameOID

CERTIFICATE_FILE = "lan-cert.pem"
KEY_FILE = "lan-key.pem"
VALID_DAYS = 20 * 365
log = logging.getLogger("ozen")

try:
    import fcntl

    def hold(handle):
        fcntl.flock(handle.fileno(), fcntl.LOCK_EX)

    def let_go(handle):
        fcntl.flock(handle.fileno(), fcntl.LOCK_UN)
except ImportError:
    import msvcrt

    def hold(handle):
        handle.seek(0)
        while True:
            try:
                msvcrt.locking(handle.fileno(), msvcrt.LK_LOCK, 1)
                return
            except OSError:
                continue

    def let_go(handle):
        handle.seek(0)
        msvcrt.locking(handle.fileno(), msvcrt.LK_UNLCK, 1)


def write_private(path, text):
    folder = os.path.dirname(os.path.abspath(path))
    fd, temp = tempfile.mkstemp(dir=folder, prefix=".private-", suffix=".tmp")
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            f.write(text)
        with contextlib.suppress(OSError):
            os.chmod(temp, 0o600)
        os.replace(temp, path)
    except BaseException:
        with contextlib.suppress(OSError):
            os.remove(temp)
        raise


def der_pin(der):
    return base64.urlsafe_b64encode(hashlib.sha256(der).digest()).decode().rstrip("=")


def certificate_pin(path):
    with open(path, "rb") as f:
        certificate = x509.load_pem_x509_certificate(f.read())
    return der_pin(certificate.public_bytes(serialization.Encoding.DER))


def publish_once(path, text):
    """Writes the file only if it isn't there yet, all at once: a server and
    the pairing page starting together each made their own certificate, and
    the QR code could carry the pin of the one the server didn't load."""
    handle, temporary = tempfile.mkstemp(dir=os.path.dirname(path), prefix=".lan-", suffix=".tmp")
    try:
        with os.fdopen(handle, "w", encoding="utf-8") as f:
            f.write(text)
            f.flush()
            # A power cut soon after the start could otherwise leave the name
            # on an empty file, which no later start could read.
            os.fsync(f.fileno())
        with contextlib.suppress(FileExistsError):
            os.link(temporary, path)
    finally:
        os.unlink(temporary)


def belongs_to(cert_path, key):
    with open(cert_path, "rb") as f:
        try:
            certificate = x509.load_pem_x509_certificate(f.read())
        except ValueError:
            log.warning("%s can't be read; making a new certificate, so phones paired to this computer need to "
                        "scan its QR code again", cert_path)
            return False
    spki = (serialization.Encoding.DER, serialization.PublicFormat.SubjectPublicKeyInfo)
    return certificate.public_key().public_bytes(*spki) == key.public_key().public_bytes(*spki)


def read_key(path):
    with open(path, "rb") as f:
        return serialization.load_pem_private_key(f.read(), password=None)


@contextlib.contextmanager
def one_at_a_time(folder):
    """The server and the pairing page mend a damaged pair one after the
    other: both read the damaged key, one published a new pair, and the
    other then deleted that key and made its own, so the QR code carried a
    pin the running server didn't serve. The lock is kept outside the
    folder, which holds only the pair, and released with the process; a
    lock that can't be made (no temporary folder) is done without, as
    before."""
    place = hashlib.sha256(os.path.normcase(os.path.realpath(folder)).encode("utf-8")).hexdigest()[:16]
    try:
        handle = open(os.path.join(tempfile.gettempdir(), f"ozen-lan-{place}.lock"), "a+b")
    except OSError:
        handle = None
    try:
        if handle:
            hold(handle)
        yield
    finally:
        if handle:
            with contextlib.suppress(OSError):
                let_go(handle)
            handle.close()


def ensure_certificate(folder):
    with one_at_a_time(folder):
        return make_or_mend(folder)


def make_or_mend(folder):
    cert_path = os.path.join(folder, CERTIFICATE_FILE)
    key_path = os.path.join(folder, KEY_FILE)
    if os.path.exists(key_path):
        try:
            read_key(key_path)
        except ValueError:
            # Its key is lost, so the old pin can't be served again: without a
            # new pair the server stopped at every start, plain port and all.
            log.warning("%s can't be read; making a new key and certificate, so phones paired to this computer "
                        "need to scan its QR code again", key_path)
            with contextlib.suppress(FileNotFoundError):
                os.remove(key_path)
    if not os.path.exists(key_path):
        publish_once(key_path, ec.generate_private_key(ec.SECP256R1()).private_bytes(
            serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8, serialization.NoEncryption()).decode("ascii"))
    # The key that won, whoever wrote it, is the one the certificate is for.
    key = read_key(key_path)
    if os.path.exists(cert_path) and not belongs_to(cert_path, key):
        with contextlib.suppress(FileNotFoundError):
            os.remove(cert_path)
    if not os.path.exists(cert_path):
        name = x509.Name([x509.NameAttribute(NameOID.COMMON_NAME, "Ozen home computer")])
        now = datetime.datetime.now(datetime.timezone.utc)
        certificate = (x509.CertificateBuilder().subject_name(name).issuer_name(name).public_key(key.public_key())
                       .serial_number(x509.random_serial_number()).not_valid_before(now - datetime.timedelta(days=1))
                       .not_valid_after(now + datetime.timedelta(days=VALID_DAYS)).sign(key, hashes.SHA256()))
        publish_once(cert_path, certificate.public_bytes(serialization.Encoding.PEM).decode("ascii"))
    return cert_path, key_path


def server_context(folder):
    cert_path, key_path = ensure_certificate(folder)
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.minimum_version = ssl.TLSVersion.TLSv1_2
    context.load_cert_chain(cert_path, key_path)
    return context
