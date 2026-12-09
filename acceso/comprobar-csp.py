#!/usr/bin/env python3
"""Comprueba que la CSP del login autoriza exactamente el script de login.html."""
import base64
import hashlib
import re
import sys
from pathlib import Path

root = Path(__file__).resolve().parent
scripts = re.findall(r"<script>(.*?)</script>", (root / "login.html").read_text(encoding="utf-8"), re.S)
allowed = set(re.findall(r"'sha256-([A-Za-z0-9+/=]+)'", (root / "src/main.rs").read_text(encoding="utf-8")))
expected = {base64.b64encode(hashlib.sha256(s.encode()).digest()).decode() for s in scripts}
if expected != allowed:
    sys.exit(f"CSP desalineada: login.html necesita {sorted(expected)} y main.rs permite {sorted(allowed)}")
print("CSP del login correcta")
