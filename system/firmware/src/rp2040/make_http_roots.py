#!/usr/bin/env python3
"""Writes http_roots.h, the roots the HTTPS client (http_client.c) trusts, from
this Mac's own system root store. Nothing comes from the network.

    python3 -I make_http_roots.py            # write the header beside this file
    python3 -I make_http_roots.py --check    # is the header still what it would write?

A root is named by its common name, exactly. One that is missing, found twice,
or out of date stops the run."""

import base64, hashlib, os, re, subprocess, sys, time

KEYCHAIN = "/System/Library/Keychains/SystemRootCertificates.keychain"

# The reasons for each. Which issuer chains to which root is as published by the
# issuers; it has not been checked against live servers.
WANTED = (
    # Let's Encrypt: Caddy's first issuer (its newer roots are cross-signed by these)
    "ISRG Root X1",
    "ISRG Root X2",
    # ZeroSSL: Caddy's second issuer, a Sectigo chain, old and new
    "USERTrust RSA Certification Authority",
    "USERTrust ECC Certification Authority",
    "Sectigo Public Server Authentication Root R46",
    "Sectigo Public Server Authentication Root E46",
    # Google Trust Services: the usual certificates of CDN proxies
    "GTS Root R1",
    "GTS Root R2",
    "GTS Root R3",
    "GTS Root R4",
    # SSL.com: another issuer CDN proxies use
    "SSL.com TLS RSA Root CA 2022",
    "SSL.com TLS ECC Root CA 2022",
    "SSL.com Root Certification Authority RSA",
    "SSL.com Root Certification Authority ECC",
    # DigiCert and Amazon: other proxies and hosting front ends
    "DigiCert Global Root G2",
    "DigiCert Global Root G3",
    "Amazon Root CA 1",
    "Amazon Root CA 3",
)


def element(data, at):
    """one DER element at "at": (tag, start of contents, end)"""
    tag, length, at = data[at], data[at + 1], at + 2
    if length & 0x80:
        count = length & 0x7F
        length = int.from_bytes(data[at:at + count], "big")
        at += count
    return tag, at, at + length


def fields(der):
    """the offset and length of the subject's whole Name, its common name, and
    the dates"""
    _, certificate, _ = element(der, 0)
    _, at, _ = element(der, certificate)                # tbsCertificate
    if der[at] == 0xA0:                                 # version
        at = element(der, at)[2]
    for _ in range(3):                                  # serial, algorithm, issuer
        at = element(der, at)[2]
    _, begin, end = element(der, at)                    # validity
    dates = []
    while begin < end:
        tag, start, begin = element(der, begin)
        text = der[start:begin].decode("ascii")
        if tag == 0x17:                                 # two digit year
            text = ("19" if text[:2] >= "50" else "20") + text
        dates.append(text)
    subject = end
    _, begin, after = element(der, subject)
    name = None
    while begin < after:                                # each RDN
        _, inner, begin = element(der, begin)
        _, pair, _ = element(der, inner)
        _, oid_start, oid_end = element(der, pair)
        if der[oid_start:oid_end] == b"\x55\x04\x03":   # commonName
            _, value, value_end = element(der, oid_end)
            name = der[value:value_end].decode("utf-8", "replace")
    return subject, after - subject, name, dates


def header():
    pem = subprocess.run(["security", "find-certificate", "-a", "-p", KEYCHAIN],
                         check=True, capture_output=True, text=True).stdout
    found = {}
    for body in re.findall(r"-----BEGIN CERTIFICATE-----(.*?)-----END CERTIFICATE-----",
                           pem, re.S):
        der = base64.b64decode("".join(body.split()))
        subject, length, name, dates = fields(der)
        found.setdefault(name, {})[der] = (subject, length, dates)

    out = ["// Made by make_http_roots.py from macOS's system root store. Do not edit.",
           "// The roots http_client.c trusts, as DER, kept in flash.", "",
           "#include <stdint.h>", ""]
    table, total = [], 0
    now = time.strftime("%Y%m%d%H%M%SZ", time.gmtime())
    for number, wanted in enumerate(WANTED):
        have = found.get(wanted, {})
        if len(have) != 1:
            sys.exit(f"{wanted}: {len(have)} certificates of that name in the store")
        (der, (subject, length, dates)), = have.items()
        if dates[1] <= now:
            sys.exit(f"{wanted}: out of date since {dates[1]}")
        total += len(der)
        out.append(f"// {wanted}, until {dates[1][:4]}-{dates[1][4:6]}-{dates[1][6:8]}")
        out.append(f"// SHA-256 {hashlib.sha256(der).hexdigest()}")
        out.append(f"static const uint8_t http_root_{number}[{len(der)}] = {{")
        for at in range(0, len(der), 16):
            out.append("  " + ",".join(f"0x{byte:02x}" for byte in der[at:at + 16]) + ",")
        out.append("};")
        out.append("")
        table.append(f"  {{ http_root_{number}, {len(der)}, {subject}, {length} }},")
    out.append(f"// {len(WANTED)} roots, {total} bytes. \"subject\" is the whole Name inside the DER")
    out.append("typedef struct {")
    out.append("  const uint8_t *der;")
    out.append("  uint16_t length, subject, subject_length;")
    out.append("} http_root_t;")
    out.append("")
    out.append("static const http_root_t http_roots[] = {")
    out += table
    out.append("};")
    return "\n".join(out) + "\n"


if __name__ == "__main__":
    path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "http_roots.h")
    text = header()
    if "--check" in sys.argv:
        with open(path) as f:
            same = f.read() == text
        print("http_roots.h is up to date" if same else "http_roots.h differs")
        sys.exit(0 if same else 1)
    with open(path, "w") as f:
        f.write(text)
    print(text[text.rindex("// ", 0, text.index("typedef")):].split("\n")[0][3:])
