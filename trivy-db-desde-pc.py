#!/usr/bin/env python3
"""Actualiza la base de Trivy del servidor pasando por este PC (el servidor no descarga nada).

Uso: python trivy-db-desde-pc.py [usuario@servidor]
"""
import hashlib, json, subprocess, sys, tempfile, urllib.request
from pathlib import Path

SERVIDOR = sys.argv[1] if len(sys.argv) > 1 else "servidoreduardo@192.168.1.94"
REPO = "https://mirror.gcr.io/v2/aquasec/trivy-db"
MANIFIESTO = "application/vnd.oci.image.manifest.v1+json"
# Se ejecuta en el servidor: vuelca el tar recibido en el volumen de Trivy, sin red.
INSTALAR = (
    "set -e; img=$(docker images --no-trunc --format '{{.ID}}' aquasec/trivy | head -1); "
    "docker run --rm -i --network none --entrypoint sh -v homelab-trivy-cache:/c $img "
    "-c 'mkdir -p /c/trivy/db && tar -xzf - -C /c/trivy/db && cat /c/trivy/db/metadata.json'"
)


def abrir(url, accept=None):
    cabeceras = {"Accept": accept} if accept else {}
    return urllib.request.urlopen(urllib.request.Request(url, headers=cabeceras), timeout=120)


capa = json.load(abrir(f"{REPO}/manifests/2", MANIFIESTO))["layers"][0]
print(f"Base de Trivy: {capa['size'] / 1e6:.0f} MB")
with tempfile.TemporaryDirectory() as tmp:
    fichero = Path(tmp, "db.tar.gz")
    suma = hashlib.sha256()
    with abrir(f"{REPO}/blobs/{capa['digest']}") as origen, fichero.open("wb") as destino:
        while trozo := origen.read(1 << 20):
            suma.update(trozo)
            destino.write(trozo)
    if "sha256:" + suma.hexdigest() != capa["digest"]:
        sys.exit("La descarga no coincide con su huella SHA-256: no se instala.")
    print("Huella correcta. Copiando al servidor...")
    with fichero.open("rb") as datos:
        subprocess.run(["ssh", "-o", "BatchMode=yes", SERVIDOR, INSTALAR], stdin=datos, check=True)
print("\nListo. Para analizar: ssh", SERVIDOR, "'~/Homelab/escanear-imagenes.sh'")
