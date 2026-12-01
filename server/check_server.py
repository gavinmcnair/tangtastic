#!/usr/bin/env python3
"""Asks a server for files the way the box does, and says what the box would
make of the answers. Read only. For use after setting a server up, above all
behind a proxy, which may add headers or change replies. docs/server.md.

    python3 check_server.py https://games.example.com/ [--cacert server_ca.pem]

It asks for the user name and password (not shown, kept nowhere). A password is
not sent over plain http, except to this computer itself.
"""
import argparse, base64, getpass, gzip, re, socket, ssl, sys
from urllib.parse import urlsplit

HEADER_ROOM = 1024      # http_get_ctx_t.leftover in the system software
DATE_ROOM = 40          # http_get_ctx_t.modified


class Reply:
    def __init__(self, raw):
        end = raw.find(b'\r\n\r\n')
        if end < 0:
            raise ValueError('no whole reply header (%d bytes came)' % len(raw))
        self.header_bytes = end + 4
        self.body = raw[end + 4:]
        lines = raw[:end].decode('latin-1').split('\r\n')
        self.status_line = lines[0]
        self.status = int(lines[0].split()[1])
        self.headers = {}
        for line in lines[1:]:
            name, _, value = line.partition(':')
            self.headers.setdefault(name.strip().lower(), value.strip())

    def objections(self, method='GET', asked_gzip=False):
        """why the box would not take this as a file; [] when it would"""
        bad = []
        if self.header_bytes > HEADER_ROOM:
            bad.append('header is %d bytes, the box has room for %d'
                       % (self.header_bytes, HEADER_ROOM))
        if ' 200 ' not in self.status_line:
            bad.append('status is ' + self.status_line)
        length = self.headers.get('content-length', '')
        if not re.fullmatch(r'\d+', length):
            bad.append('no Content-Length')
        elif method != 'HEAD' and len(self.body) != int(length):
            bad.append('%d bytes came, Content-Length says %s' % (len(self.body), length))
        if 'transfer-encoding' in self.headers:
            bad.append('Transfer-Encoding ' + self.headers['transfer-encoding'])
        coding = self.headers.get('content-encoding', 'identity').lower()
        if coding != 'identity' and not (asked_gzip and coding in ('gzip', 'x-gzip')):
            bad.append('Content-Encoding %s was not asked for' % coding)
        if len(self.headers.get('last-modified', '')) >= DATE_ROOM:
            bad.append('Last-Modified too long')
        return bad


def context(cafile=None):
    c = ssl.create_default_context(cafile=cafile)
    c.minimum_version = ssl.TLSVersion.TLSv1_2
    return c


def ask(base, path, method='GET', login=None, gzip_ok=False, cafile=None,
        address=None, tls=None, extra=(), timeout=30):
    """one request as the box writes it; "address" connects somewhere other than
    the name in "base" says; "login" is (user, password)"""
    u = urlsplit(base)
    port = u.port or (443 if u.scheme == 'https' else 80)
    head = ['%s %s HTTP/1.0' % (method, path), 'Host: %s' % u.hostname]
    if gzip_ok:
        head.append('Accept-Encoding: gzip')
    if login is not None:
        head.append('Authorization: Basic ' +
                    base64.b64encode(('%s:%s' % login).encode()).decode())
    head += list(extra) + ['Connection: close', '', '']
    s = socket.create_connection((address or u.hostname, port), timeout=timeout)
    try:
        if u.scheme == 'https':
            s = (tls or context(cafile)).wrap_socket(s, server_hostname=u.hostname)
        s.sendall('\r\n'.join(head).encode('latin-1'))
        pieces = []
        while True:
            try:
                piece = s.recv(65536)
            except (ConnectionResetError, ssl.SSLEOFError):
                break
            if not piece:
                break
            pieces.append(piece)
    finally:
        s.close()
    return Reply(b''.join(pieces))


def main():
    a = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    a.add_argument('url')
    a.add_argument('--cacert', help="the server's own authority (server_ca.pem)")
    a.add_argument('--connect', help='connect to this address instead of the name')
    a = a.parse_args()
    u = urlsplit(a.url)
    if u.scheme not in ('http', 'https') or not u.hostname:
        sys.exit('give an address such as https://games.example.com/')
    local = u.hostname in ('127.0.0.1', 'localhost', '::1')
    if u.scheme == 'http' and not local:
        sys.exit('refused: over plain http the password would be sent readable')
    prefix = u.path if u.path.endswith('/') else u.path + '/'
    base = a.url
    wrong = 0

    def say(good, what, detail=''):
        nonlocal wrong
        wrong += not good
        print('%s  %s%s' % ('ok  ' if good else 'FAIL', what, '  (%s)' % detail if detail else ''))

    def get(path, **k):
        return ask(base, prefix + path, cafile=a.cacert, address=a.connect, **k)

    try:
        r = get('catalog.txt')
    except (OSError, ValueError) as e:
        sys.exit('cannot talk to the server: %s' % e)
    opened = r.status == 200
    if opened:
        say(True, 'open server: answers without a password (right for a home network only)')
        login = None
    else:
        say(r.status == 401, 'refused without a password', r.status_line)
        user = input('User name: ')
        login = (user, getpass.getpass('Password: '))
    try:
        if not opened:
            r = get('catalog.txt', login=(login[0], login[1] + 'x'))
            say(r.status == 401, 'refused with a wrong password', r.status_line)
        sizes, plain = [], None
        for path, method, packed in (('', 'GET', False), ('catalog.txt', 'HEAD', False),
                                     ('catalog.txt', 'GET', False), ('loader.bin', 'HEAD', False),
                                     ('loader.bin', 'GET', True)):
            r = get(path, method=method, login=login, gzip_ok=packed)
            bad = r.objections(method, packed)
            sizes.append(r.header_bytes)
            say(not bad, '%s /%s%s' % (method, path, ' (gzip accepted)' if packed else ''),
                '; '.join(bad))
            if path == 'loader.bin' and not bad:
                if method == 'HEAD':
                    plain = r
                elif plain:
                    # a proxy gets whole files from our configurations: fine,
                    # only slower
                    say(True, 'sent as gzip' if r.headers.get('content-encoding') == 'gzip'
                        else 'sent whole, not compressed (expected through a proxy)')
                    say(r.headers.get('last-modified') == plain.headers.get('last-modified'),
                        'both have the same date')
                    data = gzip.decompress(r.body) if 'content-encoding' in r.headers else r.body
                    say(len(data) == int(plain.headers['content-length']), 'unpacks to its size')
        for path in ('catalog.txt.etag', '.git/config'):
            r = get(path, login=login)
            say(r.status == 404, 'not served: /' + path, r.status_line)
        r = get('catalog.txt', method='PUT', login=login, extra=['Content-Length: 0'])
        say(r.status == 405, 'writing refused', r.status_line)
    except (OSError, ValueError, KeyError, EOFError) as e:
        say(False, 'talking to the server', str(e))
        sizes = [0]
    print('largest reply header: %d of %d bytes' % (max(sizes or [0]), HEADER_ROOM))
    print('all as the box needs' if not wrong else '%d things wrong' % wrong)
    sys.exit(1 if wrong else 0)


if __name__ == '__main__':
    main()
