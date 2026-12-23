#!/usr/bin/env python3
"""Build the 중대 상벌점 Android APK without the Android SDK.

Pieces: classes.dex (from smali), a binary AndroidManifest.xml and resources.arsc
written here, the web app in assets/, and an APK Signature Scheme v2 signature.
"""
import hashlib, io, os, struct, sys, zipfile, zlib, datetime

OUT = sys.argv[1]
DEX = sys.argv[2]
WEB = sys.argv[3]          # folder with index.html, supabase.js
KEYDIR = sys.argv[4]       # where the signing key lives (made once, reused)

PKG = 'kr.sangbeol.app'
LABEL = '중대 상벌점'
VERSION_CODE, VERSION_NAME = 4, '1.3'

A = dict(theme=0x1010000, label=0x1010001, icon=0x1010002, name=0x1010003, exported=0x1010010,
         configChanges=0x101001f, minSdkVersion=0x101020c, versionCode=0x101021b, versionName=0x101021c,
         windowSoftInputMode=0x101022b, targetSdkVersion=0x1010270, allowBackup=0x1010280,
         hardwareAccelerated=0x10102d3, supportsRtl=0x10103af)
THEME = 0x103012c  # Theme.DeviceDefault.Light.NoActionBar
ICON_ID = 0x7f010000

T_REF, T_STR, T_DEC, T_HEX, T_BOOL = 0x01, 0x03, 0x10, 0x11, 0x12
ANDROID_NS = 'http://schemas.android.com/apk/res/android'


def pad4(b):
    return b + b'\0' * (-len(b) % 4)


def string_pool(strings, utf8=False):
    offs, data = [], b''
    for s in strings:
        offs.append(len(data))
        if utf8:
            e = s.encode('utf-8')
            def ln(n):
                return bytes([n]) if n < 0x80 else bytes([0x80 | (n >> 8), n & 0xff])
            data += ln(len(s)) + ln(len(e)) + e + b'\0'
        else:
            e = s.encode('utf-16-le')
            n = len(e) // 2
            assert n < 0x8000
            data += struct.pack('<H', n) + e + b'\0\0'
    data = pad4(data)
    hdr = 28
    start = hdr + 4 * len(strings)
    body = b''.join(struct.pack('<I', o) for o in offs) + data
    flags = 0x100 if utf8 else 0
    return struct.pack('<HHIIIIII', 0x0001, hdr, hdr + len(body), len(strings), 0, flags, start, 0) + body


# ---------------- binary AndroidManifest.xml ----------------
def manifest():
    # (tag, attrs, children); attr = (name, type, value)
    tree = ('manifest', [('versionCode', T_DEC, VERSION_CODE), ('versionName', T_STR, VERSION_NAME), ('package', T_STR, PKG)], [
        ('uses-sdk', [('minSdkVersion', T_DEC, 24), ('targetSdkVersion', T_DEC, 34)], []),
        ('uses-permission', [('name', T_STR, 'android.permission.INTERNET')], []),
        ('application', [('theme', T_REF, THEME), ('label', T_STR, LABEL), ('icon', T_REF, ICON_ID),
                         ('allowBackup', T_BOOL, False), ('hardwareAccelerated', T_BOOL, True), ('supportsRtl', T_BOOL, True)], [
            ('activity', [('name', T_STR, PKG + '.MainActivity'), ('exported', T_BOOL, True),
                          ('configChanges', T_HEX, 0x80 | 0x20 | 0x10 | 0x400 | 0x800 | 0x100 | 0x200 | 0x1000),
                          ('windowSoftInputMode', T_HEX, 0x10)], [
                ('intent-filter', [], [
                    ('action', [('name', T_STR, 'android.intent.action.MAIN')], []),
                    ('category', [('name', T_STR, 'android.intent.category.LAUNCHER')], []),
                ]),
            ]),
        ]),
    ])
    # attribute names with resource ids come first, in the order of the resource map
    attr_names = []
    def walk(n):
        for a in n[1]:
            if a[0] in A and a[0] not in attr_names:
                attr_names.append(a[0])
        for c in n[2]:
            walk(c)
    walk(tree)
    strings = list(attr_names)
    def sid(s):
        if s not in strings:
            strings.append(s)
        return strings.index(s)
    sid('android'); sid(ANDROID_NS)
    def collect(n):
        sid(n[0])
        for name, t, v in n[1]:
            sid(name)
            if t == T_STR:
                sid(v)
        for c in n[2]:
            collect(c)
    collect(tree)

    nodes = b''
    NONE = 0xffffffff
    nodes += struct.pack('<HHIII', 0x0100, 16, 24, 1, NONE) + struct.pack('<II', sid('android'), sid(ANDROID_NS))
    def emit(n, line=[1]):
        nonlocal nodes
        tag, attrs, kids = n
        line[0] += 1
        ab = b''
        # attributes must be sorted by resource id (no-id attrs first)
        attrs = sorted(attrs, key=lambda a: A.get(a[0], 0))
        for name, t, v in attrs:
            ns = sid(ANDROID_NS) if name in A else NONE
            if t == T_STR:
                raw, data = sid(v), sid(v)
            elif t == T_BOOL:
                raw, data = NONE, 0xffffffff if v else 0
            else:
                raw, data = NONE, v
            ab += struct.pack('<IIIHBBI', ns, sid(name), raw, 8, 0, t, data)
        body = struct.pack('<IIHHHHHH', NONE, sid(tag), 20, 20, len(attrs), 0, 0, 0) + ab
        nodes += struct.pack('<HHIII', 0x0102, 16, 16 + len(body), line[0], NONE) + body
        for k in kids:
            emit(k, line)
        nodes += struct.pack('<HHIII', 0x0103, 16, 24, line[0], NONE) + struct.pack('<II', NONE, sid(tag))
    emit(tree)
    nodes += struct.pack('<HHIII', 0x0101, 16, 24, 99, NONE) + struct.pack('<II', sid('android'), sid(ANDROID_NS))

    sp = string_pool(strings)
    rmap = b''.join(struct.pack('<I', A[n]) for n in attr_names)
    rmap = struct.pack('<HHI', 0x0180, 8, 8 + len(rmap)) + rmap
    body = sp + rmap + nodes
    return struct.pack('<HHI', 0x0003, 8, 8 + len(body)) + body


# ---------------- resources.arsc (one drawable: the icon) ----------------
def arsc():
    values = string_pool(['res/drawable/ic_launcher.png'], utf8=True)
    types = string_pool(['drawable'], utf8=True)
    keys = string_pool(['ic_launcher'], utf8=True)
    spec = struct.pack('<HHIBBHI', 0x0202, 16, 16 + 4, 1, 0, 0, 1) + struct.pack('<I', 0)
    config = struct.pack('<I', 64) + b'\0' * 60
    entry = struct.pack('<HHI', 8, 0, 0) + struct.pack('<HBBI', 8, 0, T_STR, 0)
    th = 20 + len(config)
    offsets = struct.pack('<I', 0)
    tchunk_body = config + offsets + entry
    tchunk = struct.pack('<HHIBBHII', 0x0201, th, 8 + 12 + len(tchunk_body), 1, 0, 0, 1, th + 4) + tchunk_body
    name = PKG.encode('utf-16-le').ljust(256, b'\0')
    ph = 288
    type_off = ph
    key_off = ph + len(types)
    pbody = types + keys + spec + tchunk
    pkg = struct.pack('<HHII', 0x0200, ph, ph + len(pbody), 0x7f) + name + struct.pack('<IIIII', type_off, 0, key_off, 0, 0) + pbody
    body = values + pkg
    return struct.pack('<HHII', 0x0002, 12, 12 + len(body), 1) + body


# ---------------- icon (192x192 PNG) ----------------
def icon_png(n=192):
    olive, olive2, sand = (63, 74, 36), (86, 99, 51), (217, 201, 143)
    rows = []
    r = n * 0.22
    for y in range(n):
        row = bytearray([0])
        for x in range(n):
            # rounded square
            dx = max(0, abs(x - n / 2 + .5) - (n / 2 - r)); dy = max(0, abs(y - n / 2 + .5) - (n / 2 - r))
            inside = dx * dx + dy * dy <= r * r
            if not inside:
                row += bytes((0, 0, 0, 0)); continue
            c = olive
            u, v = x / n, y / n
            # shield
            if 0.22 < u < 0.78 and 0.18 < v < 0.84:
                top = v < 0.55
                half = 0.28 if top else 0.28 * (1 - (v - 0.55) / 0.29)
                if abs(u - 0.5) < half:
                    c = sand
            # check mark
            def near(ax, ay, bx, by, w=0.045):
                px, py = u - ax, v - ay; qx, qy = bx - ax, by - ay
                t = max(0, min(1, (px * qx + py * qy) / (qx * qx + qy * qy)))
                ex, ey = px - t * qx, py - t * qy
                return ex * ex + ey * ey < w * w
            if near(0.37, 0.50, 0.47, 0.61) or near(0.47, 0.61, 0.65, 0.40):
                c = olive2 if c == olive else olive
            row += bytes((*c, 255))
        rows.append(bytes(row))
    raw = b''.join(rows)
    def ch(t, d):
        return struct.pack('>I', len(d)) + t + d + struct.pack('>I', zlib.crc32(t + d) & 0xffffffff)
    return b'\x89PNG\r\n\x1a\n' + ch(b'IHDR', struct.pack('>IIBBBBB', n, n, 8, 6, 0, 0, 0)) + ch(b'IDAT', zlib.compress(raw, 9)) + ch(b'IEND', b'')


# ---------------- zip ----------------
def build_zip():
    buf = io.BytesIO()
    z = zipfile.ZipFile(buf, 'w')
    fixed = (2024, 1, 1, 0, 0, 0)
    def add(name, data, store=False):
        zi = zipfile.ZipInfo(name, fixed)
        zi.compress_type = zipfile.ZIP_STORED if store else zipfile.ZIP_DEFLATED
        zi.external_attr = 0o644 << 16
        if store:
            off = buf.tell() + 30 + len(name.encode())
            if off % 4:
                L = 4 + ((-(off + 4)) % 4)
                zi.extra = struct.pack('<HH', 0xD935, L - 4) + b'\0' * (L - 4)
        z.writestr(zi, data)
    add('AndroidManifest.xml', manifest())
    add('classes.dex', open(DEX, 'rb').read())
    add('resources.arsc', arsc(), store=True)
    add('res/drawable/ic_launcher.png', icon_png(), store=True)
    for f in sorted(os.listdir(WEB)):
        add('assets/' + f, open(os.path.join(WEB, f), 'rb').read())
    z.close()
    return buf.getvalue()


# ---------------- APK Signature Scheme v2 ----------------
def load_key():
    from cryptography.hazmat.primitives.asymmetric import rsa
    from cryptography.hazmat.primitives import serialization, hashes
    from cryptography import x509
    from cryptography.x509.oid import NameOID
    os.makedirs(KEYDIR, exist_ok=True)
    kp, cp = os.path.join(KEYDIR, 'sign-key.pem'), os.path.join(KEYDIR, 'sign-cert.der')
    if not os.path.exists(kp):
        key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
        name = x509.Name([x509.NameAttribute(NameOID.COMMON_NAME, 'Sangbeol App')])
        now = datetime.datetime(2026, 12, 1)
        cert = (x509.CertificateBuilder().subject_name(name).issuer_name(name).public_key(key.public_key())
                .serial_number(x509.random_serial_number()).not_valid_before(now)
                .not_valid_after(now + datetime.timedelta(days=365 * 30)).sign(key, hashes.SHA256()))
        open(kp, 'wb').write(key.private_bytes(serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8, serialization.NoEncryption()))
        open(cp, 'wb').write(cert.public_bytes(serialization.Encoding.DER))
    key = serialization.load_pem_private_key(open(kp, 'rb').read(), None)
    cert = open(cp, 'rb').read()
    return key, cert


def lp(b):
    return struct.pack('<I', len(b)) + b


def sign_v2(apk):
    from cryptography.hazmat.primitives import serialization, hashes
    from cryptography.hazmat.primitives.asymmetric import padding
    eocd = apk.rfind(b'PK\x05\x06')
    cd_size, cd_off = struct.unpack('<II', apk[eocd + 12:eocd + 20])
    entries, cd, eo = apk[:cd_off], apk[cd_off:cd_off + cd_size], apk[eocd:]
    def chunks(b):
        return [b[i:i + 1048576] for i in range(0, len(b), 1048576)]
    parts = chunks(entries) + chunks(cd) + chunks(eo)
    digs = b''.join(hashlib.sha256(b'\xa5' + struct.pack('<I', len(c)) + c).digest() for c in parts)
    top = hashlib.sha256(b'\x5a' + struct.pack('<I', len(parts)) + digs).digest()
    key, cert = load_key()
    ALG = 0x0103  # RSASSA-PKCS1-v1_5 with SHA2-256
    signed = lp(lp(struct.pack('<I', ALG) + lp(top))) + lp(lp(cert)) + lp(b'')
    sig = key.sign(signed, padding.PKCS1v15(), hashes.SHA256())
    pub = key.public_key().public_bytes(serialization.Encoding.DER, serialization.PublicFormat.SubjectPublicKeyInfo)
    signer = lp(signed) + lp(lp(struct.pack('<I', ALG) + lp(sig))) + lp(pub)
    value = lp(lp(signer))
    pair = struct.pack('<Q', 4 + len(value)) + struct.pack('<I', 0x7109871a) + value
    size = len(pair) + 8 + 16
    block = struct.pack('<Q', size) + pair + struct.pack('<Q', size) + b'APK Sig Block 42'
    new_eo = eo[:16] + struct.pack('<I', cd_off + len(block)) + eo[20:]
    return entries + block + cd + new_eo


apk = sign_v2(build_zip())
open(OUT, 'wb').write(apk)
print('wrote', OUT, len(apk), 'bytes')
