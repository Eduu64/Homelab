"""Componente independiente; integrar en el recolector existente, no es un servicio.

Guarda una muestra cada 30 minutos del día en curso. Solo escribe en disco
cuando empieza una franja o un día nuevo, para no desgastar la memoria eMMC
del equipo con una transacción cada pocos segundos, y cachea la lectura que
sirve el panel hasta que cambian los datos.
"""
import sqlite3
import json
from datetime import datetime, timezone
from zoneinfo import ZoneInfo

SLOT = 1800


class DailyHistory:
    def __init__(self, path, tz='Europe/Madrid'):
        self.tz = ZoneInfo(tz)
        self.db = sqlite3.connect(path)
        self.db.execute('PRAGMA secure_delete=ON')
        self.db.execute('CREATE TABLE IF NOT EXISTS samples (slot INTEGER PRIMARY KEY, day TEXT NOT NULL, metrics TEXT NOT NULL)')
        self.db.commit()
        self.day = None
        self.slot = None
        self.cache = None

    def tick(self, metrics=None, now=None):
        """Call periodically on the same thread, even without a new sample."""
        now = now or datetime.now(timezone.utc)
        if now.tzinfo is None:
            raise ValueError('Timezone-aware datetime required')
        day = now.astimezone(self.tz).date().isoformat()
        slot = int(now.timestamp()) // SLOT * SLOT
        if day != self.day:
            with self.db:
                self.db.execute('DELETE FROM samples WHERE day != ?', (day,))
            self.day = day
            self.slot = None
            self.cache = None
        if metrics is not None and slot != self.slot:
            with self.db:
                self.db.execute('INSERT OR IGNORE INTO samples VALUES (?, ?, ?)', (slot, day, json.dumps(metrics, separators=(',', ':'), allow_nan=False)))
            self.slot = slot
            self.cache = None

    def read(self, now=None):
        self.tick(now=now)
        if self.cache is None:
            self.cache = [(datetime.fromtimestamp(s, timezone.utc).astimezone(self.tz).isoformat(), json.loads(m))
                          for s, m in self.db.execute('SELECT slot, metrics FROM samples ORDER BY slot')]
        return list(self.cache)

    def close(self):
        self.db.close()
