"""Resúmenes de seguridad que otros procesos dejan en volúmenes de solo lectura.

- /seguridad/trivy.json: análisis semanal de imágenes (escanear-imagenes.sh).
- /drive-estado/cuarentena.json: PDFs apartados por Drive-PDF (opcional).

Solo se releen cuando cambia la fecha del fichero, y se limitan en tamaño para
que un fichero inesperado no dispare la memoria de Monitor (64 MB).
"""
import json
import os

MAX_BYTES = 256 * 1024


class SummaryFile:
    def __init__(self, path):
        self.path = path
        self.stamp = None
        self.data = None

    def read(self):
        try:
            stat = os.stat(self.path)
        except OSError:
            self.stamp, self.data = None, None
            return None
        stamp = (stat.st_mtime_ns, stat.st_size)
        if stamp != self.stamp:
            self.stamp = stamp
            try:
                if stat.st_size > MAX_BYTES:
                    raise ValueError('demasiado grande')
                with open(self.path, encoding='utf-8') as stream:
                    data = json.load(stream)
                self.data = data if isinstance(data, dict) else None
            except (OSError, ValueError):
                self.data = None
        return self.data


def _text(value, limit=160):
    return str(value)[:limit] if value is not None else None


def trivy_summary(data):
    if not data:
        return None
    images = []
    for item in (data.get('images') or [])[:40]:
        if not isinstance(item, dict):
            continue
        images.append({
            'image': _text(item.get('image')),
            'critical': int(item.get('critical') or 0),
            'high': int(item.get('high') or 0),
            'error': _text(item.get('error')),
            'top': [{k: _text(v.get(k), 80) for k in ('id', 'pkg', 'severity', 'fixed')}
                    for v in (item.get('top') or [])[:5] if isinstance(v, dict)],
        })
    return {'scanned': float(data.get('scanned') or 0), 'dbUpdated': float(data.get('dbUpdated') or 0) or None, 'images': images,
            'critical': sum(i['critical'] for i in images), 'high': sum(i['high'] for i in images)}


def drive_summary(data):
    if not data:
        return None
    return {
        'updated': float(data.get('updated') or 0),
        'quarantined': int(data.get('quarantined') or 0),
        'last': [{'name': _text(e.get('name'), 120), 'reason': _text(e.get('reason')), 'time': float(e.get('time') or 0)}
                 for e in (data.get('last') or [])[:10] if isinstance(e, dict)],
    }


class SecurityState:
    def __init__(self, trivy='/seguridad/trivy.json', drive='/drive-estado/cuarentena.json'):
        self.trivy = SummaryFile(trivy)
        self.drive = SummaryFile(drive)
        self.notified_scan = None
        self.notified_quarantine = None

    def snapshot(self):
        return {'trivy': trivy_summary(self.trivy.read()), 'drive': drive_summary(self.drive.read())}

    def alerts(self, snapshot):
        """Devuelve avisos nuevos (una vez por análisis o por PDF apartado)."""
        found = []
        trivy = snapshot.get('trivy')
        if trivy and trivy['scanned'] != self.notified_scan:
            first = self.notified_scan is None
            self.notified_scan = trivy['scanned']
            if trivy['critical'] and not first:
                worst = [i for i in trivy['images'] if i['critical']][:5]
                found.append(('Trivy: vulnerabilidades críticas',
                              '\n'.join(f"{i['image']} · {i['critical']} críticas, {i['high']} altas" for i in worst)))
        drive = snapshot.get('drive')
        if drive is not None:
            count = drive['quarantined']
            if self.notified_quarantine is not None and count > self.notified_quarantine:
                last = drive['last'][0] if drive['last'] else {}
                found.append(('Drive-PDF: archivo en cuarentena',
                              f"{last.get('name') or 'PDF'} · {last.get('reason') or 'motivo no indicado'}"))
            self.notified_quarantine = count
        return found
