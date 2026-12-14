#!/usr/bin/env python3
"""Exercise the installed module through HTTP in a clean runtime container."""
import http.client
import http.server
from pathlib import Path
import socket
import subprocess
import tempfile
import threading
import time


class Backend(http.server.BaseHTTPRequestHandler):
    count = 0

    def do_GET(self):
        type(self).count += 1
        self.send_response(200)
        self.send_header('Cache-Control', 'max-age=600')
        self.end_headers()
        self.wfile.write(str(type(self).count).encode())

    def log_message(self, *args):
        pass


def main():
    backend = http.server.HTTPServer(('127.0.0.1', 0), Backend)
    threading.Thread(target=backend.serve_forever, daemon=True).start()
    with socket.socket() as sock:
        sock.bind(('127.0.0.1', 0))
        port = sock.getsockname()[1]
    with tempfile.TemporaryDirectory() as root:
        vcl = Path(root) / 'test.vcl'
        vcl.write_text('''vcl 4.1;
import cachetag;
backend default { .host = "127.0.0.1"; .port = "%s"; }
sub vcl_init { new tags = cachetag.namespace("overlay"); }
sub vcl_recv {
    if (req.method == "PURGE") {
        set req.http.Purged = tags.purge("experiment");
        return (synth(200));
    }
}
sub vcl_backend_response { tags.add("experiment"); }
sub vcl_hit { if (tags.stale()) { return (restart); } }
sub vcl_deliver { if (tags.stale()) { return (restart); } }
''' % backend.server_port)
        with (Path(root) / 'daemon.log').open('w+') as log:
            daemon = subprocess.Popen(['varnishd', '-j', 'none', '-F', '-n', root + '/instance',
                                       '-a', f'127.0.0.1:{port}', '-f', str(vcl)], stdout=log, stderr=log)
            try:
                def request(method):
                    conn = http.client.HTTPConnection('127.0.0.1', port, timeout=10)
                    conn.request(method, '/')
                    response = conn.getresponse()
                    body = response.read()
                    assert response.status == 200, (response.status, body)
                    conn.close()
                    return body
                for attempt in range(100):
                    assert daemon.poll() is None, 'daemon exited during startup'
                    try:
                        first = request('GET')
                        break
                    except ConnectionRefusedError:
                        time.sleep(.1)
                else:
                    raise AssertionError('daemon startup timed out')
                assert request('GET') == first and Backend.count == 1, 'cache hit failed'
                request('PURGE')
                second = request('GET')
                assert second != first and Backend.count == 2, 'tag invalidation failed'
                assert request('GET') == second and Backend.count == 2
                assert daemon.poll() is None
                status = subprocess.check_output(['varnishadm', '-n', root + '/instance', 'status'], text=True)
                assert 'running' in status, status
                print('PASS: import, tag, cache hit, purge, refetch, subsequent hit, daemon healthy')
            finally:
                daemon.terminate()
                daemon.wait(timeout=20)
                log.seek(0)
                print(log.read())
    backend.shutdown()


if __name__ == '__main__':
    main()
