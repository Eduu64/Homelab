import json
import math
import os
import secrets
from pathlib import Path


class MonitorSettings:
    def __init__(self, defaults, shutdown, path='/data/settings.json'):
        self.defaults = {**defaults, "shutdown": shutdown}
        self.path = Path(path)
        self.token = os.getenv('MONITOR_SETTINGS_TOKEN', '')
        self.values = dict(self.defaults)
        try:
            self.values.update(self.validate(json.loads(self.path.read_text(encoding='utf-8'))))
        except FileNotFoundError:
            pass
        except (ValueError, OSError) as error:
            print(f'Ajustes guardados no disponibles: {error}', flush=True)

    def validate(self, data):
        fields = {
            'reportMinutes': (0, 1440),
            'thermalRepeat': (1, 120),
        }
        if not isinstance(data, dict) or not data.keys() <= self.defaults.keys():
            raise ValueError('Campos de ajustes desconocidos.')
        merged = {**self.values, **data}
        for name in ("warn", "shutdown"):
            value = merged[name]
            if type(value) not in (int, float) or not math.isfinite(value) or not 30 <= value <= 105:
                raise ValueError("Los umbrales deben estar entre 30 y 105 °C.")
        if merged["warn"] > 95 or merged["warn"] >= merged["shutdown"]:
            raise ValueError("El aviso debe ser inferior al apagado y como máximo 95 °C.")
        for name, value in data.items():
            if name in ("warn", "shutdown"):
                continue
            if name in fields:
                low, high = fields[name]
                if type(value) is not int or not low <= value <= high:
                    raise ValueError(f'{name} debe estar entre {low} y {high}.')
            elif type(value) is not bool:
                raise ValueError(f'{name} debe ser verdadero o falso.')
        return data

    def public(self):
        return {**self.values, 'editable': bool(self.token)}

    def authorize(self, token):
        return bool(self.token) and secrets.compare_digest(self.token.encode(), token.encode())

    def save(self, data):
        values = {**self.values, **self.validate(data)}
        tmp = self.path.with_suffix('.tmp')
        fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
        with os.fdopen(fd, 'w', encoding='utf-8') as stream:
            json.dump(values, stream)
            stream.flush()
            os.fsync(stream.fileno())
        os.replace(tmp, self.path)
        self.values = values
        return self.public()

