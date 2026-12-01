#!/usr/bin/env python3
"""The web server for the box: Caddy over a published copy of sdcard/.

    core_server.py [PORT]        publish, serve, and keep publishing changes (18090)
    core_server.py --publish     publish once and stop
    core_server.py --check       verify the published copy (changes nothing)
Options: --directory SOURCE (sdcard/), --serve FOLDER (serve/), --bind ADDRESS

Caddy serves FOLDER/root, which only this program writes:

    X               a copy of sdcard/X (a clone: on this disk it takes no room)
    X.etag          a hash of its contents, sent as the ETag
    X.gz            gzip of it, for files of 64 KB or more that shrink by a tenth
    X.gz.etag       the hash of that
    .index.html     in every folder: its list, in the form the menu reads

Caddy itself does not notice that a .gz or .etag is out of date, so they are
removed before a file is replaced and written again from the new contents: what
stands beside a file always belongs to it, and the file itself is swapped in one
step. A change under sdcard/ is published
once the file has stopped changing, within a few seconds. A file whose contents
have not changed keeps its published date, so nothing fetches it again.

A file of your own ending .gz is served as it is stored, like any other, and is
not compressed again. The one exception: X.gz beside your own X is not published,
as that name belongs to the copy made from X. Names starting with a dot or ending
.etag are not published.
"""
import argparse, ctypes, hashlib, html, json, os, shutil, signal, subprocess
import sys, threading, time, urllib.parse, zlib
from concurrent.futures import ThreadPoolExecutor

SMALLEST = 64 * 1024        # the same in the system software (UNPACK_FROM)
WORTH = 0.90                # a .gz must be no bigger than this part of its file
LEVEL = 9
WINDOW = 16 + 15            # gzip wrapping, its usual 32 KB window
FORMAT = 'published-1-%d-%d' % (WINDOW, LEVEL)
INDEX = '.index.html'
EVERY = 2.0                 # seconds between looks for changes


def offered(name, beside):
    """"beside": every name in the same folder"""
    if name.startswith('.') or name.endswith('.etag'):
        return False
    return not (name.endswith('.gz') and name[:-3] in beside)


def scan(source):
    """-> ({relative file: stamp}, {relative folder: (folder names, file names)})"""
    files, folders = {}, {}
    for top, dirs, names in os.walk(source, followlinks=True):
        rel = os.path.relpath(top, source)
        rel = '' if rel == '.' else rel
        dirs[:] = sorted(d for d in dirs if not d.startswith('.'))
        here = []
        beside = set(names)
        for n in names:
            if not offered(n, beside):
                continue
            try:
                s = os.stat(os.path.join(top, n))
            except OSError:
                continue
            if os.path.isfile(os.path.join(top, n)):
                files[os.path.join(rel, n)] = [s.st_size, s.st_mtime_ns, s.st_ctime_ns, s.st_ino]
                here.append(n)
        folders[rel] = (list(dirs), here)
    return files, folders


def listing(rel, dirs, names):
    """the page Python's own web server writes for a folder, which the menu reads"""
    shown = html.escape('/' + (rel + '/' if rel else ''), quote=False)
    title = f'Directory listing for {shown}'
    r = ['<!DOCTYPE HTML>', '<html lang="en">', '<head>', '<meta charset="utf-8">',
         '<style type="text/css">\n:root {\ncolor-scheme: light dark;\n}\n</style>',
         f'<title>{title}</title>\n</head>', f'<body>\n<h1>{title}</h1>', '<hr>\n<ul>']
    entries = [n + '/' for n in dirs] + list(names)
    for e in sorted(entries, key=lambda e: e.rstrip('/').lower()):
        r.append('<li><a href="%s">%s</a></li>'
                 % (urllib.parse.quote(e, errors='surrogatepass'), html.escape(e, quote=False)))
    r.append('</ul>\n<hr>\n</body>\n</html>\n')
    return '\n'.join(r).encode('utf-8', 'surrogateescape')


def pack(data):
    c = zlib.compressobj(LEVEL, zlib.DEFLATED, WINDOW)      # no name, no date inside
    return c.compress(data) + c.flush()


def unpack(packed):
    d = zlib.decompressobj(WINDOW)
    data = d.decompress(packed) + d.flush()
    if not d.eof or d.unused_data:
        raise ValueError('not exactly one gzip stream')
    return data


def tag(data):
    return '"%s"' % hashlib.sha256(data).hexdigest()[:32]


def remove(path):
    try:
        os.remove(path)
    except FileNotFoundError:
        pass


def write(path, data, mtime_ns=None):
    """the server never sees half a file"""
    part = os.path.join(os.path.dirname(path), '.part-' + os.urandom(6).hex())
    try:
        with open(part, 'wb') as f:
            f.write(data)
        if mtime_ns is not None:
            os.utime(part, ns=(mtime_ns, mtime_ns))
        os.replace(part, path)
    finally:
        remove(part)


def clone(source, to):
    """a private copy that shares the disk's blocks where the disk can (APFS)"""
    try:
        libc = ctypes.CDLL(None, use_errno=True)
        if libc.clonefile(os.fsencode(os.path.realpath(source)), os.fsencode(to), 0) == 0:
            return
    except AttributeError:
        pass
    shutil.copy2(source, to)


class Publisher:

    def __init__(self, source, folder):
        self.source = os.path.abspath(source)
        self.folder = os.path.abspath(folder)
        self.root = os.path.join(self.folder, 'root')
        self.note = os.path.join(self.folder, 'state.json')
        self.seen = {}                      # changed files, as last looked at
        try:
            with open(self.note) as f:
                state = json.load(f)
            if state['format'] != FORMAT or state['source'] != self.source:
                raise ValueError
            self.files = state['files']
        except (OSError, ValueError, KeyError):
            self.files = {}
        if not self.files and os.path.exists(self.root):
            shutil.rmtree(self.root)        # ours alone: made again from the source
        os.makedirs(self.root, exist_ok=True)

    def save(self):
        write(self.note, json.dumps({'format': FORMAT, 'source': self.source,
                                     'files': self.files}).encode())

    def unlink_beside(self, rel):
        at = os.path.join(self.root, rel)
        for ending in ('.gz', '.gz.etag', '.etag'):
            remove(at + ending)

    def unlink(self, rel):
        """what stands beside a file goes first, then the file"""
        self.unlink_beside(rel)
        remove(os.path.join(self.root, rel))

    def publish(self, rel, stamp):
        """-> True when the published contents changed, None to try again later"""
        source = os.path.join(self.source, rel)
        at = os.path.join(self.root, rel)
        if os.path.isdir(at):
            shutil.rmtree(at)
        os.makedirs(os.path.dirname(at), exist_ok=True)
        part = os.path.join(os.path.dirname(at), '.part-' + os.urandom(6).hex())
        try:
            clone(source, part)
            s = os.stat(source)
            if [s.st_size, s.st_mtime_ns, s.st_ctime_ns, s.st_ino] != stamp:
                return None
            with open(part, 'rb') as f:
                data = f.read()
            if len(data) != stamp[0]:
                return None
            mine = tag(data)
            old = self.files.get(rel)
            if old and old['tag'] == mine and os.path.isfile(at) and \
               (not old['gz'] or os.path.isfile(at + '.gz')):
                old['source'] = stamp       # the same contents: leave it all alone
                return False
            packed = None
            if len(data) >= SMALLEST and not rel.endswith('.gz'):
                packed = pack(data)
            if packed is not None and len(packed) > len(data) * WORTH:
                packed = None
            if packed is not None and unpack(packed) != data:
                raise RuntimeError('the copy of %s does not unpack to it' % rel)
            # the file itself stays until the new one takes its place in one
            # step: it is never missing
            self.unlink_beside(rel)
            os.utime(part, ns=(stamp[1], stamp[1]))
            os.replace(part, at)
            write(at + '.etag', mine.encode())
            if packed is not None:
                write(at + '.gz.etag', tag(packed).encode())
                write(at + '.gz', packed, stamp[1])
            self.files[rel] = {'source': stamp, 'tag': mine, 'gz': packed is not None}
            return True
        except FileNotFoundError:
            return None
        finally:
            remove(part)

    def look(self, settle):
        """one pass; "settle": publish only what has not changed since the last
        -> (files published, files removed, lists written)"""
        files, folders = scan(self.source)
        if not folders:
            raise RuntimeError('no such folder: ' + self.source)
        # a file of yours called X.gz and the copy made from X share a name: when
        # one takes over from the other, the old one must be gone first
        removed = 0
        for rel in [r for r in self.files if r not in files
                    and (r.endswith('.gz') or r + '.gz' in files)]:
            self.unlink(rel)
            del self.files[rel]
            removed += 1
        due = []
        for rel, stamp in files.items():
            old = self.files.get(rel)
            if old and old['source'] == stamp and os.path.isfile(os.path.join(self.root, rel)):
                continue
            if not settle or self.seen.get(rel) == stamp:
                due.append(rel)
        self.seen = {r: s for r, s in files.items()
                     if self.files.get(r, {}).get('source') != s}
        published = 0
        with ThreadPoolExecutor(max_workers=3) as pool:      # zlib lets others run
            for changed in pool.map(lambda r: self.publish(r, files[r]), due):
                published += changed is True

        # lists name only what is published; they change before files disappear
        lists = 0
        for rel, (dirs, names) in folders.items():
            at = os.path.join(self.root, rel)
            if os.path.isfile(at):
                self.unlink(rel)
                self.files.pop(rel, None)
            os.makedirs(at, exist_ok=True)
            page = listing(rel, dirs, [n for n in names if os.path.join(rel, n) in self.files])
            index = os.path.join(at, INDEX)
            try:
                with open(index, 'rb') as f:
                    same = f.read() == page
            except OSError:
                same = False
            if not same or not os.path.isfile(index + '.etag'):
                remove(index + '.etag')
                write(index, page)
                write(index + '.etag', tag(page).encode())
                lists += 1

        for rel in [r for r in self.files if r not in files]:
            self.unlink(rel)
            del self.files[rel]
            removed += 1
        for top, _, _ in os.walk(self.root, topdown=False):
            rel = os.path.relpath(top, self.root)
            if rel != '.' and rel not in folders:
                shutil.rmtree(top, ignore_errors=True)
        if due or removed or lists:
            self.save()
        return published, removed, lists

    def check(self):
        files, folders = scan(self.source)
        wrong = []
        for rel in sorted(set(files) | set(self.files)):
            at = os.path.join(self.root, rel)
            try:
                data = open(os.path.join(self.source, rel), 'rb').read()
                assert open(at, 'rb').read() == data, 'differs from the source'
                assert open(at + '.etag').read() == tag(data), 'wrong tag'
                assert os.path.exists(at + '.gz') == self.files[rel]['gz'], 'copy missing or extra'
                if self.files[rel]['gz']:
                    packed = open(at + '.gz', 'rb').read()
                    assert unpack(packed) == data, 'copy does not unpack to it'
                    assert open(at + '.gz.etag').read() == tag(packed), 'wrong tag of the copy'
            except (OSError, ValueError, KeyError, AssertionError, zlib.error) as e:
                wrong.append('%s: %s' % (rel, e))
        for rel, (dirs, names) in folders.items():
            try:
                page = open(os.path.join(self.root, rel, INDEX), 'rb').read()
                assert page == listing(rel, dirs, names), 'list differs'
                assert open(os.path.join(self.root, rel, INDEX + '.etag')).read() == tag(page), 'wrong tag'
            except (OSError, AssertionError) as e:
                wrong.append('list of /%s: %s' % (rel, e))
        for w in wrong:
            print(w)
        copies = sum(f['gz'] for f in self.files.values())
        print('%d files, %d with a gzip copy, %d folder lists: %d wrong'
              % (len(files), copies, len(folders), len(wrong)))
        return not wrong


def log_line(line):
    """Caddy's log, one short line per request"""
    try:
        e = json.loads(line)
        if e.get('logger', '').startswith('http.log.access'):
            q = e['request']
            sent = e.get('resp_headers', {})
            print('%s - - [%s] "%s %s %s" %s %s%s' % (
                q.get('remote_ip'), time.strftime('%d/%b/%Y %H:%M:%S', time.localtime(e['ts'])),
                q.get('method'), q.get('uri'), q.get('proto'), e.get('status'), e.get('size'),
                ' gzip' if 'Content-Encoding' in sent else ''), flush=True)
        elif e.get('level') in ('error', 'fatal', 'panic'):
            print(line.rstrip(), flush=True)
    except (ValueError, KeyError, TypeError):
        print(line.rstrip(), flush=True)


def serve(publisher, port, bind):
    caddy = shutil.which('caddy') or '/opt/homebrew/bin/caddy'
    if not os.path.exists(caddy):
        sys.exit('caddy not found')
    here = os.path.dirname(os.path.abspath(__file__))
    env = dict(os.environ, CORE_ROOT=publisher.root, CORE_PORT=str(port), CORE_BIND=bind)
    p = subprocess.Popen([caddy, 'run', '--config', os.path.join(here, 'Caddyfile'),
                          '--adapter', 'caddyfile'], env=env, stdin=subprocess.DEVNULL,
                         stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    threading.Thread(target=lambda: [log_line(l) for l in p.stdout], daemon=True).start()
    stop = threading.Event()
    for s in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP):
        if signal.getsignal(s) != signal.SIG_IGN:
            signal.signal(s, lambda *a: stop.set())
    print('serving %s through Caddy on %s port %d' % (publisher.source, bind, port), flush=True)
    last = None
    try:
        while not stop.wait(EVERY):
            if p.poll() is not None:
                sys.exit('Caddy stopped (%s)' % p.returncode)
            try:
                done = publisher.look(settle=True)
                if any(done):
                    print('published %d, removed %d, lists %d' % done, flush=True)
                last = None
            except Exception as e:           # keep serving what is published
                if str(e) != last:
                    print('publishing failed: %s' % e, flush=True)
                    last = str(e)
    finally:
        if p.poll() is None:
            p.terminate()
            try:
                p.wait(10)
            except subprocess.TimeoutExpired:
                p.kill()


def main():
    top = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..')
    a = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    a.add_argument('port', nargs='?', type=int, default=18090)
    a.add_argument('--directory', default=os.path.join(top, 'sdcard'))
    a.add_argument('--serve', default=os.path.join(top, 'serve'))
    a.add_argument('--bind', default='0.0.0.0')
    a.add_argument('--publish', action='store_true')
    a.add_argument('--check', action='store_true')
    a = a.parse_args()
    if not os.path.isdir(a.directory):
        sys.exit('no such folder: ' + a.directory)
    publisher = Publisher(a.directory, a.serve)
    if a.check:
        sys.exit(0 if publisher.check() else 1)
    started = time.time()
    done = publisher.look(settle=False)
    print('published %d, removed %d, lists %d' % done + ' in %.1f s' % (time.time() - started),
          flush=True)
    if not a.publish:
        serve(publisher, a.port, a.bind)


if __name__ == '__main__':
    main()
