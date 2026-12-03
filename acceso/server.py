import base64
import hashlib
import hmac
import os
import secrets
import time
from http.cookies import CookieError, SimpleCookie
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path
from urllib.parse import parse_qs

KEY = base64.b32decode(Path('/run/secrets/totp').read_text().strip().upper())
if len(KEY) < 20:
    raise ValueError('Clave TOTP demasiado corta')
PAGE = Path('/app/login.html').read_bytes()
sessions = {}
last_step = -1
failures = []

def code_for(step):
    digest = hmac.digest(KEY, step.to_bytes(8, 'big'), hashlib.sha1)
    offset = digest[-1] & 15
    value = int.from_bytes(digest[offset:offset+4], 'big') & 0x7fffffff
    return f'{value % 1000000:06d}'

class Access(BaseHTTPRequestHandler):
    def setup(self):
        super().setup()
        self.connection.settimeout(4)

    def reply(self, status, body=b'', headers=()):
        self.send_response(status)
        self.send_header('Cache-Control', 'no-store')
        self.send_header('Content-Type', 'text/html; charset=utf-8')
        self.send_header('Content-Length', str(len(body)))
        self.send_header('Content-Security-Policy', "default-src 'none'; style-src 'unsafe-inline'; form-action 'self'; frame-ancestors 'none'")
        for name, value in headers:
            self.send_header(name, value)
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        global last_step
        if self.path == '/_login':
            return self.reply(200, PAGE)
        if self.path not in ('/check', '/check-poweroff'):
            return self.reply(404)
        cookie = SimpleCookie()
        try:
            cookie.load(self.headers.get('Cookie', ''))
        except (CookieError, ValueError):
            return self.reply(401)
        scheme = self.headers.get('X-Homelab-Scheme')
        token = cookie.get('hl_lan_session' if scheme == 'https' else 'hl_vpn_session')
        if not (scheme in ('https', 'http') and token and
                sessions.get((scheme, token.value), 0) > time.monotonic()):
            return self.reply(401)
        if self.path == '/check-poweroff':
            now = time.monotonic()
            failures[:] = [t for t in failures if t > now - 60]
            supplied = self.headers.get('X-Homelab-Poweroff-Code', '')
            step = int(time.time()) // 30
            if len(failures) >= 8:
                return self.reply(403)
            if step <= last_step or not supplied.isascii() or not hmac.compare_digest(supplied, code_for(step)):
                failures.append(now)
                return self.reply(403)
            last_step = step
        return self.reply(204)

    def do_POST(self):
        global last_step
        if self.path != '/_login':
            return self.reply(404)
        scheme = self.headers.get('X-Homelab-Scheme')
        if scheme not in ('http', 'https') or self.headers.get('Origin') != scheme + '://' + self.headers.get('Host', ''):
            return self.reply(403)
        if self.headers.get_content_type() != 'application/x-www-form-urlencoded':
            return self.reply(415)
        try:
            length = int(self.headers.get('Content-Length', '0'))
            if not 0 < length <= 64:
                return self.reply(413)
            supplied = parse_qs(self.rfile.read(length).decode('ascii')).get('code', [''])[0]
        except ValueError:
            return self.reply(400)
        now = time.monotonic()
        failures[:] = [t for t in failures if t > now-60]
        if len(failures) >= 8:
            return self.reply(429, b'Espera un minuto para volver a intentarlo.')
        step = int(time.time()) // 30
        if step <= last_step or not supplied.isascii() or not hmac.compare_digest(supplied, code_for(step)):
            failures.append(now)
            return self.reply(403, PAGE.replace(b'<form', b'<p role="alert">Introduce un nuevo c&#243;digo.</p><form', 1))
        last_step = step
        for token in list(sessions):
            if sessions[token] <= now:
                del sessions[token]
        token = secrets.token_urlsafe(32)
        sessions[(scheme, token)] = now + 3600
        name = 'hl_lan_session' if scheme == 'https' else 'hl_vpn_session'
        secure = '; Secure' if scheme == 'https' else ''
        self.reply(303, headers=[('Set-Cookie', f'{name}={token}; HttpOnly; SameSite=Strict; Path=/; Max-Age=3600{secure}'), ('Location','/')])

    def log_message(self, *args):
        pass

if __name__ == '__main__':
    HTTPServer(('0.0.0.0', 9090), Access).serve_forever()
