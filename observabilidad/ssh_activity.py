"""Lee inicios de sesión aceptados por OpenSSH desde el registro del host."""
import ipaddress
import os
import re
from collections import deque
from datetime import datetime
from pathlib import Path
from threading import Thread
from time import sleep

ACCEPTED = re.compile(
    r"\bsshd(?:-session)?\[\d+\]: Accepted [\w@./+-]+ for "
    r"([\w.@+-]{1,64}) from (\S+) port \d+\b",
    re.ASCII,
)
WINDOW = 256 * 1024


def parse_login(line):
    match = ACCEPTED.search(line)
    if not match:
        return None
    user, address = match.groups()
    try:
        address = str(ipaddress.ip_address(address))
    except ValueError:
        return None
    return {"user": user, "ip": address, "time": line[:match.start()].strip()}


class SSHActivity:
    def __init__(self, path):
        self.path = Path(path)
        self.cursor = None
        self.events = deque(maxlen=20)
        self.snapshot = {"available": False, "events": []}

    def poll(self):
        try:
            with self.path.open("rb") as log:
                stat = os.fstat(log.fileno())
                identity = (stat.st_dev, stat.st_ino)
                first = self.cursor is None
                offset = 0
                if not first and self.cursor[0] == identity:
                    offset = self.cursor[1] if self.cursor[1] <= stat.st_size else 0
                start = max(offset, stat.st_size - WINDOW)
                log.seek(start)
                data = log.read(stat.st_size - start)
        except OSError:
            self.snapshot = {"available": False, "events": list(reversed(self.events))}
            return []

        end = data.rfind(b"\n") + 1
        lines = data[:end].splitlines()
        if start > offset:
            lines = lines[1:]
        found = []
        for line in lines:
            event = parse_login(line.decode("utf-8", errors="replace"))
            if event:
                event["time"] = event["time"] or datetime.now().astimezone().isoformat(timespec="seconds")
                self.events.append(event)
                found.append(event)
        self.cursor = (identity, start + end)
        self.snapshot = {"available": True, "events": list(reversed(self.events))}
        return [] if first else found

    def start(self, notify):
        def watch():
            while True:
                count = len(self.poll())
                if count:
                    notify(count)
                sleep(15)
        Thread(target=watch, name="ssh-activity", daemon=True).start()
