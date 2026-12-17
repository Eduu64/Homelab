"""Expose only the Docker metadata that Monitor uses, on a private Unix socket."""
import http.client
import json
import os
import re
import socket
from http.server import BaseHTTPRequestHandler

DAEMON = '/var/run/docker.sock'
RELAY = os.getenv('METRICS_SOCKET', '/run/monitor-docker/metrics.sock')
MAX_RESPONSE = 4 * 1024 * 1024
CONTAINER = re.compile(r'/containers/[0-9a-f]{64}/(json|stats\?stream=false)')


class UnixConnection(http.client.HTTPConnection):
    def __init__(self):
        super().__init__('docker', timeout=4)

    def connect(self):
        self.sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.sock.settimeout(self.timeout)
        self.sock.connect(DAEMON)


def read_metadata(path):
    match = CONTAINER.fullmatch(path)
    if path != '/containers/json?all=1' and not match:
        return 404, {}
    with UnixConnectionContext() as client:
        client.request('GET', path)
        response = client.getresponse()
        if response.status != 200:
            return 502, {}
        raw = response.read(MAX_RESPONSE + 1)
        if len(raw) > MAX_RESPONSE:
            return 502, {}
        payload = json.loads(raw)
    if not match:
        keys = ('Id', 'Names', 'State', 'Status', 'Image')
        # Los contenedores de un solo uso (escaneo, copias) no se vigilan: su fin no es una caída.
        payload = [{key: item.get(key) for key in keys} for item in payload
                   if 'homelab.efimero' not in (item.get('Labels') or {})]
    elif match[1] == 'json':
        payload = {'RestartCount': payload.get('RestartCount', 0)}
    else:
        payload = {key: payload.get(key, {}) for key in ('cpu_stats', 'precpu_stats', 'memory_stats')}
    return 200, payload


class UnixConnectionContext(UnixConnection):
    def __enter__(self):
        return self

    def __exit__(self, *_):
        self.close()


class Handler(BaseHTTPRequestHandler):
    def setup(self):
        super().setup()
        self.connection.settimeout(5)

    def do_GET(self):
        try:
            status, data = read_metadata(self.path)
        except (OSError, ValueError, TypeError, AttributeError, http.client.HTTPException):
            status, data = 502, {}
        body = json.dumps(data).encode()
        self.send_response(status)
        self.send_header('Content-Type', 'application/json')
        self.send_header('Content-Length', str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *args):
        pass


if __name__ == '__main__':
    from socketserver import UnixStreamServer

    if os.path.lexists(RELAY):
        os.unlink(RELAY)
    with UnixStreamServer(RELAY, Handler) as server:
        os.chmod(RELAY, 0o660)
        server.serve_forever()
