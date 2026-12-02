import json
import secrets
import threading
import time
from collections import deque
from datetime import datetime
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path
from subprocess import TimeoutExpired

from daily_history import DailyHistory


class Dashboard:
    def __init__(self, settings_store=None, request_poweroff=None):
        self.history = DailyHistory('/data/history.db')
        self.payload = b'{}'
        self.summary = b'{}'
        self.remote_payload = b'{}'
        self.poweroff_available = request_poweroff is not None
        self.poweroff_requested = False
        self.last = 0
        self.last_docker = 0
        self.containers = None
        self.docker_worker = None
        self.cpu = None
        self.recent = deque(maxlen=361)
        self.html = Path(__file__).with_name('dashboard.html').read_text(encoding='utf-8')
        owner = self

        class Handler(BaseHTTPRequestHandler):
            def do_GET(self):
                policy = "default-src 'none'; frame-ancestors 'self'; base-uri 'none'; form-action 'none'"
                if self.path == '/':
                    nonce = secrets.token_urlsafe(18)
                    body = owner.html.replace('__NONCE__', nonce).encode()
                    kind = 'text/html; charset=utf-8'
                    policy += f"; script-src 'nonce-{nonce}'; style-src 'nonce-{nonce}'; connect-src 'self'"
                elif self.path == '/api/portal-summary':
                    body, kind = owner.summary, 'application/json'
                elif self.path == '/api/remote-status':
                    body, kind = owner.remote_payload, 'application/json'
                elif self.path == '/api/status':
                    body, kind = owner.payload, 'application/json'
                else:
                    self.send_error(404)
                    return
                self.send_response(200)
                for header, value in {
                    'Content-Type': kind,
                    'Content-Length': str(len(body)),
                    'Cache-Control': 'no-store',
                    'Content-Security-Policy': policy,
                    'X-Content-Type-Options': 'nosniff',
                    'Referrer-Policy': 'no-referrer',
                }.items():
                    self.send_header(header, value)
                self.end_headers()
                self.wfile.write(body)

            def reply_json(self, code, data):
                body = json.dumps(data).encode()
                self.send_response(code)
                self.send_header('Content-Type', 'application/json')
                self.send_header('Cache-Control', 'no-store')
                self.send_header('X-Content-Type-Options', 'nosniff')
                self.send_header('Content-Length', str(len(body)))
                self.end_headers()
                self.wfile.write(body)

            def same_origin(self, *, required=False):
                host = self.headers.get('Host', '')
                origin = self.headers.get('Origin', '')
                if self.headers.get('Sec-Fetch-Site') in ('cross-site', 'same-site'):
                    return False
                if origin:
                    return bool(host) and origin in (f'http://{host}', f'https://{host}')
                return not required

            def do_POST(self):
                if self.path != '/api/poweroff':
                    self.send_error(404)
                    return
                if not self.same_origin(required=True):
                    return self.reply_json(403, {'error': 'Origen no permitido.'})
                if settings_store is None or not settings_store.authorize(self.headers.get('X-Monitor-Token', '')):
                    return self.reply_json(401, {'error': 'Clave de Monitor incorrecta o desactivada.'})
                if request_poweroff is None:
                    return self.reply_json(503, {'error': 'Apagado remoto no disponible.'})
                if not owner.poweroff_requested:
                    try:
                        if not request_poweroff():
                            return self.reply_json(503, {'error': 'El equipo rechazó la orden de apagado.'})
                    except (OSError, TimeoutExpired):
                        return self.reply_json(503, {'error': 'El equipo no pudo tramitar la orden de apagado.'})
                    owner.poweroff_requested = True
                return self.reply_json(202, {'ok': True})

            def do_PUT(self):
                if self.path != '/api/settings':
                    self.send_error(404)
                    return
                reply = self.reply_json
                if not self.same_origin():
                    return reply(403, {'error': 'Origen no permitido.'})
                if settings_store is None or not settings_store.authorize(self.headers.get('X-Monitor-Token', '')):
                    return reply(401, {'error': 'Clave de ajustes incorrecta o desactivada.'})
                if self.headers.get_content_type() != 'application/json':
                    return reply(415, {'error': 'Se espera JSON.'})
                try:
                    size = int(self.headers.get('Content-Length', 0))
                    if not 0 < size <= 2048:
                        raise ValueError('Tamaño incorrecto.')
                    data = json.loads(self.rfile.read(size))
                    return reply(200, settings_store.save(data))
                except ValueError as exc:
                    return reply(400, {'error': str(exc)})
                except OSError:
                    return reply(503, {'error': 'No se pudo guardar en el volumen de Monitor.'})

            def log_message(self, *args):
                pass

            def setup(self):
                super().setup()
                self.connection.settimeout(3)

        self.server = HTTPServer(('0.0.0.0', 8088), Handler)
        threading.Thread(target=self.server.serve_forever, daemon=True).start()

    def tick(self, temps, mem_info, cpu_lines, ips, disks, containers, name, state,
             host, uptime, ssh, *, os_name, format_uptime, format_size, discord, settings, stats=None):
        now = time.monotonic()
        if now - self.last < 10:
            return
        self.last = now
        _, total, busy = cpu_lines()[0]
        old = self.cpu
        self.cpu = (total, busy)
        cpu = round(100 * (busy-old[1]) / max(1, total-old[0]), 1) if old else None
        mem = mem_info()
        disk = disks().get('/')
        metrics = dict(cpu=cpu, ram=round(100*mem['used']/max(1, mem['total']), 1),
                       temp=max(temps.values()) if temps else None,
                       disk=round(100*disk.used/max(1, disk.total), 1) if disk else None)
        details = dict(ram=f"{format_size(mem['used'])} / {format_size(mem['total'])}",
                       disk=f"{format_size(disk.used)} / {format_size(disk.total)}" if disk else None)
        if now - self.last_docker >= 30 and not (self.docker_worker and self.docker_worker.is_alive()):
            self.last_docker = now

            def collect():
                try:
                    items = []
                    for container in containers():
                        item = {'name': name(container), 'state': state(container), 'image': container.get('Image') if isinstance(container, dict) else None}
                        if stats is not None and item['state'] in ('running', 'unhealthy'):
                            cpu_pct, ram, ram_pct = stats(container['Id'])
                            item.update(cpu=cpu_pct, ram=format_size(ram) if ram is not None else None, ramPct=ram_pct)
                        items.append(item)
                    self.containers = sorted(items, key=lambda c: c['name'])
                except (OSError, ValueError, KeyError, TypeError):
                    self.containers = None

            self.docker_worker = threading.Thread(target=collect, daemon=True)
            self.docker_worker.start()

        updated = time.time()
        self.recent.append((datetime.fromtimestamp(updated).astimezone().isoformat(), {'cpu': cpu}))
        while self.recent and datetime.fromisoformat(self.recent[0][0]).timestamp() < updated - 3600:
            self.recent.popleft()
        self.history.tick(metrics)
        visible_ssh = ssh
        if not settings['sshDetails']:
            visible_ssh = {'available': ssh['available'], 'events': [{'time': row['time']} for row in ssh['events']]}
        seconds = uptime()
        self.summary = json.dumps(dict(
            metrics=metrics, details=details, recent=list(self.recent), updated=updated,
        ), allow_nan=False).encode()
        payload = dict(metrics=metrics, details=details, history=self.history.read(),
            recent=list(self.recent), host=host, os=os_name, ips=ips(), uptime=seconds,
            uptimeText=format_uptime(seconds), containers=self.containers, ssh=visible_ssh,
            updated=updated, discord=discord, settings=settings, poweroff_available=self.poweroff_available and settings['editable'])
        self.payload = json.dumps(payload, allow_nan=False).encode()
        remote = dict(payload, ips=[], ssh={'available': False, 'events': []},
                      settings=dict(settings, editable=False), poweroff_available=False)
        self.remote_payload = json.dumps(remote, allow_nan=False).encode()
