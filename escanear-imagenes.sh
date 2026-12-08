#!/bin/sh
# Analiza con Trivy las imágenes de los contenedores en marcha y deja un
# resumen en seguridad/trivy.json, que Monitor muestra en el portal y avisa
# por Discord si aparecen vulnerabilidades críticas nuevas.
# Uso: ./escanear-imagenes.sh   (lo lanza cada semana homelab-trivy.timer)
set -eu
cd "$(dirname "$0")"
image=${TRIVY_IMAGE:-aquasec/trivy:0.77.0@sha256:6c905f47039ccead7e05e9c452b9a880e02d5a410d7eb6b70fa71fd9f7f54a36}
severity=${TRIVY_SEVERITY:-HIGH,CRITICAL}
umask 022
mkdir -p seguridad
work=$(mktemp -d /var/tmp/homelab-trivy.XXXXXX)
trap 'rm -rf "$work"' EXIT
docker volume create homelab-trivy-cache >/dev/null
# Aislamiento: Trivy nunca recibe el socket de Docker. Solo el paso que
# descarga la base de vulnerabilidades tiene red; el análisis de cada imagen
# corre sin red, con raíz de solo lectura y sin capacidades, sobre una copia
# exportada con docker save que se borra al terminar.
mkdir -p "$work/tmp"
limits="--memory ${TRIVY_MEMORY:-160m} --memory-swap ${TRIVY_MEMORY:-160m} --cpus 1 --pids-limit 64 --cap-drop ALL --security-opt no-new-privileges:true --read-only -v $work/tmp:/tmp"
# shellcheck disable=SC2086
if [ "${TRIVY_DESCARGAR:-1}" = 1 ]; then
 docker run --rm $limits -v homelab-trivy-cache:/root/.cache "$image" image --download-db-only --quiet
 # Base Java (~1,5 GB): necesaria si alguna imagen incluye .jar.
 docker run --rm $limits -v homelab-trivy-cache:/root/.cache "$image" image --download-java-db-only --quiet
fi
docker ps --format '{{.Image}}' | sort -u > "$work/images"
n=0
while IFS= read -r ref; do
 [ -n "$ref" ] || continue
 n=$((n + 1))
 python3 -c 'import json,sys; print(json.dumps({"ArtifactName": sys.argv[1], "Error": "No se pudo exportar la imagen"}))' "$ref" > "$work/$n.json"
 docker save -o "$work/image.tar" "$ref" || continue
 # shellcheck disable=SC2086
 status=0
 docker run --rm $limits --network none -v homelab-trivy-cache:/root/.cache:ro \
  -v "$work/image.tar:/scan/image.tar:ro" "$image" image --quiet --skip-db-update --skip-java-db-update --offline-scan \
  --scanners vuln --severity "$severity" --ignore-unfixed --format json \
  --cache-backend memory --input /scan/image.tar > "$work/$n.out" 2> "$work/$n.err" || status=$?
 if [ "$status" != 0 ]; then
  python3 - "$ref" "$status" "$work/$n.err" > "$work/$n.json" <<'PY'
import json, re, sys
ref, status, err = sys.argv[1], sys.argv[2], open(sys.argv[3], errors="replace").read()
last = re.sub(r"\x1b\[[0-9;]*m|[\x00-\x1f]", " ", (err.strip().splitlines() or ["Error desconocido"])[-1])[-200:]
print(json.dumps({"ArtifactName": ref, "Error": "Memoria insuficiente (sube TRIVY_MEMORY)" if status == "137" else last}))
PY
 else
  python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); d["ArtifactName"]=sys.argv[2]; json.dump(d,open(sys.argv[3],"w"))' "$work/$n.out" "$ref" "$work/$n.json"
 fi
 rm -f "$work/image.tar" "$work/$n.out"
done < "$work/images"
python3 - "$work" "$n" > seguridad/trivy.tmp <<'PY'
import json, sys, time
from pathlib import Path
work, count = Path(sys.argv[1]), int(sys.argv[2])
images = []
for i in range(1, count + 1):
    data = json.loads((work / f"{i}.json").read_text() or "{}")
    found = {}
    for result in data.get("Results") or []:
        for v in result.get("Vulnerabilities") or []:
            found[(v.get("VulnerabilityID"), v.get("PkgName"))] = v
    vulns = sorted(found.values(), key=lambda v: (v.get("Severity") != "CRITICAL", v.get("VulnerabilityID", "")))
    images.append({
        "image": data.get("ArtifactName", "?"),
        "error": data.get("Error"),
        "critical": sum(v.get("Severity") == "CRITICAL" for v in vulns),
        "high": sum(v.get("Severity") == "HIGH" for v in vulns),
        "top": [{"id": v.get("VulnerabilityID"), "pkg": v.get("PkgName"), "severity": v.get("Severity"),
                 "fixed": v.get("FixedVersion")} for v in vulns[:5]],
    })
images.sort(key=lambda item: (-item["critical"], -item["high"], item["image"]))
print(json.dumps({"scanned": time.time(), "images": images}, separators=(",", ":")))
PY
mv seguridad/trivy.tmp seguridad/trivy.json
printf 'Resumen guardado en %s/seguridad/trivy.json (%s imágenes)\n' "$PWD" "$n"
