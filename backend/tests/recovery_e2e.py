#!/usr/bin/env python3
"""Black-box playback and source history test using loopback-only HTTP/NNTP and synthetic media.

No real provider, indexer, account, credential or deployed service is contacted.
Supply the built backend binary. Requires ffmpeg and ffprobe. Evidence lives outside Git.
"""
import argparse
from contextlib import contextmanager
import hashlib
import http.server
import json
import os
from pathlib import Path
import shutil
import socket
import socketserver
import sqlite3
import subprocess
import tempfile
import threading
import time
import urllib.error
import urllib.request
import zlib

ARTICLE = 128 * 1024


def fnv(data):
    h = 0xcbf29ce484222325
    for b in data:
        h = ((h ^ b) * 0x100000001b3) & 0xffffffffffffffff
    return f'{h:016x}'


def yenc(data, name, part, start, total, corrupt=False):
    lines = []
    encoded = bytearray()
    for value in data:
        value = (value + 42) & 255
        if value in (0, 10, 13, 61):
            encoded.extend((61, (value + 64) & 255))
        else:
            encoded.append(value)
        if len(encoded) >= 128:
            lines.append(bytes(encoded)); encoded.clear()
    if encoded: lines.append(bytes(encoded))
    crc = zlib.crc32(data) ^ (1 if corrupt else 0)
    body = (f'=ybegin part={part} line=128 size={total} name={name}\r\n'
            f'=ypart begin={start+1} end={start+len(data)}\r\n').encode()
    body += b'\r\n'.join(lines) + b'\r\n'
    body += f'=yend size={len(data)} part={part} pcrc32={crc:08x}\r\n'.encode()
    return b'\r\n'.join(b'.'+line if line.startswith(b'.') else line for line in body.split(b'\r\n'))


class NNTP(socketserver.StreamRequestHandler):
    def handle(self):
        try:
            self.exchange()
        except (ConnectionResetError, BrokenPipeError):
            # Restart intentionally drops pooled provider sockets.
            return

    def exchange(self):
        self.wfile.write(b'200 isolated synthetic NNTP\r\n')
        while True:
            raw = self.rfile.readline()
            if not raw: return
            command = raw.decode().strip()
            verb = command.split(' ', 1)[0].upper()
            if verb == 'AUTHINFO': response = b'281 accepted fixture account\r\n'
            elif verb == 'GROUP': response = b'211 100 1 100 fixture\r\n'
            elif verb in ('BODY', 'STAT'):
                mid = command.split(' ', 1)[1].strip('<>')
                with self.server.lock:
                    key = f'{verb} {mid}'
                    self.server.calls[key] = self.server.calls.get(key, 0) + 1
                data = self.server.articles.get(mid)
                if data is None: response = b'430 missing fixture article\r\n'
                elif verb == 'STAT': response = f'223 1 <{mid}>\r\n'.encode()
                else: response = f'222 1 <{mid}>\r\n'.encode() + data + b'.\r\n'
            elif verb == 'QUIT':
                self.wfile.write(b'205 closing\r\n'); return
            else: response = b'500 unsupported fixture command\r\n'
            self.wfile.write(response)


class TCP(socketserver.ThreadingTCPServer):
    allow_reuse_address = True
    daemon_threads = True


class Catalog(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args): pass
    def do_GET(self):
        calls = self.server.calls
        calls[self.path] = calls.get(self.path, 0) + 1
        if self.path == '/transient.nzb' and calls[self.path] == 1:
            self.send_error(503)
            return
        body = self.server.documents.get(self.path)
        self.send_response(200 if body is not None else 404)
        self.send_header('Content-Length', str(len(body or b'')))
        self.end_headers()
        if body: self.wfile.write(body)


def start_server(server):
    threading.Thread(target=server.serve_forever, daemon=True).start()
    return server


def request_json(url, body=None, headers=None):
    headers = dict(headers or {})
    if body is not None:
        headers['Content-Type'] = 'application/json'
    request = urllib.request.Request(url, data=None if body is None else json.dumps(body).encode(),
                                     headers=headers)
    with urllib.request.urlopen(request, timeout=15) as response:
        return json.load(response)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--binary', required=True, type=Path)
    parser.add_argument('--output', type=Path)
    args = parser.parse_args()
    binary = args.binary.resolve()
    out = args.output or Path(tempfile.mkdtemp(prefix='velvet-recovery-e2e-'))
    out.mkdir(parents=True, exist_ok=True)
    if any((out/name).exists() for name in ('fixture.db','velvet-analytics.db','velvet-admin-key')):
        parser.error('--output contains state from a previous run; choose a fresh directory')
    out = out.resolve()
    fixture = out/'fixture'; fixture.mkdir(exist_ok=True)
    ffmpeg = shutil.which('ffmpeg')
    subprocess.run([ffmpeg, '-v','error','-y','-f','lavfi','-i','testsrc2=size=640x360:rate=30',
                    '-f','lavfi','-i','sine=frequency=440:sample_rate=48000','-t','20',
                    '-c:v','libx264','-preset','veryfast','-b:v','2M','-maxrate','2M','-bufsize','2M',
                    '-x264-params','nal-hrd=cbr:filler=1','-g','60','-c:a','aac','-movflags','+faststart',
                    str(fixture/'clip.mp4')], check=True)
    original = (fixture/'clip.mp4').read_bytes()
    primary, secondary, documents = {}, {}, {}
    for case in ('control', 'missing', 'transient'):
        segments = []
        for index, start in enumerate(range(0, len(original), ARTICLE)):
            chunk = original[start:start+ARTICLE]
            mid = f'{case}-{index}@fixture.invalid'
            body = yenc(chunk, 'clip.mp4', index + 1, start, len(original))
            if case != 'missing' or index != 12:
                secondary[mid] = body
                primary[mid] = (yenc(chunk, 'clip.mp4', index + 1, start, len(original), corrupt=True)
                                if case == 'control' and index == 8 else body)
            segments.append(f'<segment bytes="{len(body)}" number="{index+1}">{mid}</segment>')
        assert len(segments) > 12
        documents['/'+case+'.nzb'] = (
            '<nzb><file subject="&quot;clip.mp4&quot; yEnc"><groups><group>fixture</group></groups>'
            '<segments>' + ''.join(segments) + '</segments></file></nzb>').encode()
    servers = []
    try:
        for articles in [primary, secondary]:
            server=TCP(('127.0.0.1',0),NNTP);server.articles=articles;server.calls={};server.lock=threading.Lock();servers.append(start_server(server))
        catalog=http.server.ThreadingHTTPServer(('127.0.0.1',0),Catalog);catalog.documents=documents;catalog.calls={};servers.append(start_server(catalog))
        sock=socket.socket();sock.bind(('127.0.0.1',0));port=sock.getsockname()[1];sock.close()
        cfg=out/'velvet-fixture.toml';db=out/'fixture.db'
        config=f'bind="127.0.0.1"\nport={port}\ndb_path={json.dumps(str(db))}\n'
        config+='\n[stream_buffer]\nenabled=true\nlookahead_seconds=15\nffprobe_binary='+json.dumps(shutil.which('ffprobe'))+'\n'
        for index,server in enumerate(servers[:2]):
            config+=f'\n[[providers]]\nname="fixture-{index}"\nhost="127.0.0.1"\nport={server.server_address[1]}\ntls=false\nusername="fixture"\npassword="fixture"\nmax_connections=8\n'
        cfg.write_text(config);cfg.chmod(0o600)
        env={k:v for k,v in os.environ.items() if not k.startswith(('VELVET_','NNTP_','TMDB_'))}
        env.update(VELVET_CONFIG=str(cfg),VELVET_DB=str(db),RUST_LOG='info')
        base = f'http://127.0.0.1:{port}'
        cases = {name: f'http://127.0.0.1:{catalog.server_port}/{name}.nzb'
                 for name in ('control', 'transient', 'missing')}
        urls = {name: base + '/stream/' + fnv(nzb.encode()) for name, nzb in cases.items()}

        @contextmanager
        def backend():
            with (out/'backend.log').open('ab') as log:
                proc = subprocess.Popen([str(binary), 'serve'], cwd=out, env=env,
                                        stdout=log, stderr=subprocess.STDOUT)
                try:
                    for _ in range(100):
                        if proc.poll() is not None:
                            raise RuntimeError('Backend exited; see isolated backend.log')
                        try:
                            with socket.create_connection(('127.0.0.1', port), timeout=.1):
                                break
                        except OSError:
                            time.sleep(.1)
                    else:
                        raise RuntimeError('Backend did not bind')
                    yield
                finally:
                    proc.terminate()
                    try:
                        proc.wait(timeout=10)
                    except subprocess.TimeoutExpired:
                        proc.kill()
                        proc.wait()

        def read(name, viewer, end=None):
            headers = {'X-Velvet-Playback-Session': viewer}
            if end is not None:
                headers['Range'] = f'bytes=0-{end}'
            request = urllib.request.Request(urls[name], headers=headers)
            with urllib.request.urlopen(request, timeout=30) as response:
                assert response.status == 206
                assert response.read() == original[:end+1 if end is not None else None]

        def rejected(name, viewer, status, reason):
            try:
                read(name, viewer, 65535)
            except urllib.error.HTTPError as error:
                assert error.code == status, error.code
                assert error.headers.get('x-velvet-stream-error') == reason, error.headers
                if status == 503:
                    assert int(error.headers.get('retry-after')) > 0
            else:
                raise AssertionError(f'{name} returned playable data')

        def assert_source_report(expected_sessions):
            # Poll the public dashboard, not the underlying event tables. The
            # recorder commits asynchronously. Keep the generated key private.
            admin_key = (out/'velvet-admin-key').read_text().strip()
            assert admin_key and (out/'velvet-admin-key').stat().st_mode & 0o077 == 0
            deadline = time.monotonic() + 10
            while time.monotonic() < deadline:
                report = request_json(base + '/admin/api/recovery?days=2',
                                      headers={'Authorization': 'Bearer ' + admin_key})
                summary = report['summary']
                if summary['sessionsWithSkips'] == expected_sessions:
                    break
                time.sleep(.05)
            else:
                raise AssertionError('Missing a shared source skip on the dashboard')
            assert summary['sourcesRejected'] == 1, 'Transient outage or fallback marked bad'
            assert summary['sourcesSkipped'] == 1, 'Shared source counted twice'
            assert report['reasons'] == [{'reason': 'article_missing', 'count': 1}]
            assert report['coverage']['droppedEvents'] == 0
            assert not any(word in json.dumps(report) for word in ('fixture.invalid', '.nzb', admin_key))

        def missing_calls():
            return (catalog.calls.get('/missing.nzb', 0),
                    *(sum(count for key, count in provider.calls.items() if ' missing-' in key)
                      for provider in servers[:2]))

        with backend():
            # Seed only public stream identities, never cached verdicts or telemetry.
            with sqlite3.connect(db) as connection:
                connection.executemany(
                    'INSERT INTO stream_registrations (sid,nzb_url,touched_at) VALUES (?,?,?)',
                    [(fnv(url.encode()), url, int(time.time()*1000)) for url in cases.values()])
            read('control', 'viewer-a', 65535)
            assert servers[0].calls['BODY control-0@fixture.invalid'] == 1
            heartbeat = {'sessionId': 'viewer-a', 'generation': 1, 'positionMs': 0,
                         'durationMs': 20000, 'bufferedPositionMs': 1000, 'playing': True}
            deadline = time.monotonic() + 45
            while time.monotonic() < deadline:
                request = urllib.request.Request(urls['control'] + '/playback',
                    data=json.dumps(heartbeat).encode(), headers={'Content-Type': 'application/json'})
                with urllib.request.urlopen(request, timeout=10) as response:
                    response.read()
                health = request_json(urls['control'] + '/health?sessionId=viewer-a')
                ahead = health['exactRecovery'].get('verifiedAheadSeconds')
                if isinstance(ahead, (int, float)) and ahead > 5:
                    break
                time.sleep(.3)
            else:
                raise AssertionError(f'No verified lookahead: {health}')
            read('control', 'viewer-a')
            assert servers[1].calls['BODY control-8@fixture.invalid'] > 0, 'No fallback on corrupt primary'
            rejected('transient', 'viewer-a', 503, 'upstream_unavailable')
            read('transient', 'viewer-b')
            assert catalog.calls['/transient.nzb'] == 2

            # Start from a valid prefix. Background STAT should find the later gap,
            # and the next watch must fail before a new NZB, STAT or BODY request.
            read('missing', 'viewer-a', 65535)
            deadline = time.monotonic() + 15
            while time.monotonic() < deadline:
                if request_json(urls['missing'] + '/health')['status'] == 'incomplete':
                    break
                time.sleep(.05)
            else:
                raise AssertionError('The background check missed a confirmed gap')
            assert all(p.calls['STAT missing-12@fixture.invalid'] > 0 for p in servers[:2])
            before = missing_calls()
            rejected('missing', 'viewer-b', 502, 'missing_articles')
            assert missing_calls() == before, 'Repeated watch retried a known failed source'
            assert_source_report(1)

        # The default server still verifies and decodes each article even when
        # speculative read-ahead is turned off. Exercise that path on restart.
        cfg.write_text(config.replace('enabled=true', 'enabled=false'))
        fallback_count = servers[1].calls['BODY control-8@fixture.invalid']
        with backend():
            rejected('missing', 'viewer-c', 502, 'missing_articles')
            assert missing_calls() == before, 'Restart lost the shared failure history'
            read('transient', 'viewer-c', 65535)
            read('control', 'viewer-c')
            assert servers[1].calls['BODY control-8@fixture.invalid'] > fallback_count
            assert_source_report(2)

            # Measure a repeated request from a client with a stale URL. Time
            # the entire loopback HTTP refusal, including Python overhead.
            # Exclude warmup. Only the network call count is a test invariant.
            skip_ms = []
            for attempt in range(105):
                start = time.perf_counter()
                rejected('missing', 'viewer-c', 502, 'missing_articles')
                if attempt >= 5:
                    skip_ms.append((time.perf_counter() - start) * 1000)
            skip_ms.sort()
            assert missing_calls() == before, 'Known bad source was probed again'

        result = {'passed': True, 'network': 'loopback only',
                  'original_sha256': hashlib.sha256(original).hexdigest(),
                  'verified_ahead_seconds': ahead, 'transient_retry_succeeded': True,
                  'backup_provider_delivered_checked_article': True,
                  'dashboard': {'sources_rejected': 1, 'sources_skipped': 1, 'sessions_with_skips': 2},
                  'known_failure_http_ms': {'samples': len(skip_ms), 'p50': round(skip_ms[49], 3),
                                            'p95': round(skip_ms[94], 3)},
                  'repeat_missing_source_requests': 0, 'restart_missing_source_requests': 0}
        (out/'results.json').write_text(json.dumps(result, indent=2)+'\n')
        print(json.dumps(result, indent=2))
    finally:
        for server in servers:
            server.shutdown()
            server.server_close()


if __name__ == '__main__':
    main()
