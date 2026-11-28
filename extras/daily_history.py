"""Componente independiente; integrar en el recolector existente, no es un servicio."""
import sqlite3
import json
from datetime import datetime, timezone
from zoneinfo import ZoneInfo

class DailyHistory:
    def __init__(self, path, tz='Europe/Madrid'):
        self.tz = ZoneInfo(tz)
        self.db = sqlite3.connect(path)
        self.db.execute('PRAGMA secure_delete=ON')
        self.db.execute('CREATE TABLE IF NOT EXISTS samples (slot INTEGER PRIMARY KEY, day TEXT NOT NULL, metrics TEXT NOT NULL)')
        self.db.commit()
    def tick(self, metrics=None, now=None):
        """Call periodically on the same thread, even without a new sample."""
        now = now or datetime.now(timezone.utc)
        if now.tzinfo is None:
            raise ValueError('Timezone-aware datetime required')
        day = now.astimezone(self.tz).date().isoformat()
        slot = int(now.timestamp()) // 1800 * 1800
        with self.db:
            self.db.execute('DELETE FROM samples WHERE day != ?', (day,))
            if metrics is not None:
                self.db.execute('INSERT OR IGNORE INTO samples VALUES (?, ?, ?)', (slot, day, json.dumps(metrics, separators=(',', ':'), allow_nan=False)))
    def read(self, now=None):
        self.tick(now=now)
        return [(datetime.fromtimestamp(s, timezone.utc).astimezone(self.tz).isoformat(), json.loads(m)) for s,m in self.db.execute('SELECT slot, metrics FROM samples ORDER BY slot')]
    def close(self):
        self.db.close()
