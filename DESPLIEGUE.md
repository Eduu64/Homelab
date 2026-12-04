# Despliegue de Homelab

## Instalación inicial

En el host Linux instala Docker Engine con Compose, Git, Python 3, OpenSSL y mkcert. Usa un usuario autorizado para ejecutar Docker. Clona Homelab y App-Calculo como directorios hermanos. Construye la imagen local desde App-Calculo con `docker compose build calculo`. No arranques ese proyecto por separado si Homelab va a servir el puerto 8091.

Dentro de Homelab:

1. Copia `observabilidad/env.example.txt` a `observabilidad/.env`. Guarda allí el token y canales de Discord. Configura `MONITOR_SETTINGS_TOKEN` si quieres habilitar la administración y el apagado.
2. Crea el login TOTP. Genera el secreto una sola vez, con `umask 077`, usando Python para imprimir `base64.b32encode(secrets.token_bytes(20)).decode()`. Guarda el resultado en `private-access/totp`, con propietario UID/GID 65534 y permiso 0400. Mantén `private-access` privado. Importa el secreto en tu autenticador como TOTP SHA-1, seis dígitos, 30 segundos. Evita sobrescribirlo al actualizar.
3. Ejecuta `./certificado-lan.sh` y sigue [HTTPS en la LAN](HTTPS-LAN.md). Instala en los clientes únicamente la raíz pública que indica mkcert.
4. Si necesitas el apagado, ejecuta `./instalar-apagado.sh` en el host antes de arrancar.
5. Ejecuta `./install.sh`. Si tu subred difiere de 192.168.1.0/24, exporta HOMELAB_LAN_CIDR con el rango real. Abre la dirección HTTPS impresa y prueba el login y el estado de Monitor.

Cada repositorio de aplicación tiene su propia guía. Las redes internas y la imagen de Tinyproxy se crean al instalar Homelab. Arranca las aplicaciones externas después de ese paso.

## Tailscale

En Access controls crea tag:homelab y concede a tu cuenta los puertos remotos que uses: 80 para portada y Monitor, 8080 para QUIZES, 8090 para Drive-PDF, 3000 para Boletines, 8840 para LaTeX y 8091 para App-Cálculo. Revisa las reglas comodín, ya que las concesiones se suman. El despliegue actual usa reenvío TCP dentro de Tailscale. Una política limitada a 443 requiere una migración distinta.

Configura TAILSCALE_IMAGE (imagen oficial fijada por digest) y una clave etiquetada de un uso en TS_AUTHKEY dentro de .env con permisos 0600. Ejecuta `./install.sh --tailscale`. Consulta la IP con `docker compose -f compose.yml -f compose.tailscale.yml exec -T tailscale tailscale ip -4`. Conecta tu móvil a Tailscale y abre `http://IP_TAILSCALE/`. Guarda el volumen tailscale-state y retira la clave de un uso del .env después del registro.

## Actualización y verificación

Ejecuta `git pull --ff-only origin main` y repite el instalador con el mismo modo LAN o Tailscale. Comprueba login LAN y VPN, un informe de Discord y el acceso a cada app. Para migrar un Monitor independiente, conserva una copia del historial y usa `./migrar-monitor.sh /ruta/al/Monitor --tailscale` (omite la opción si solo usas LAN).

El WAF empieza en detección. Valida PDF, LaTeX y los avisos antes de activar el bloqueo. Consulta [WAF](WAF.md) y [privacidad](PRIVACIDAD.md). El recolector en producción sigue siendo Python y conserva el socket Docker. La migración a Rust y la reducción de autoridad necesitan una implementación y verificación independientes.
