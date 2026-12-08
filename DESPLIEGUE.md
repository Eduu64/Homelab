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

El WAF empieza en detección. Valida PDF, LaTeX y los avisos antes de activar el bloqueo. Consulta [WAF](WAF.md) y [privacidad](PRIVACIDAD.md). El recolector predeterminado sigue siendo Python y conserva el socket Docker.


## Caché Rust opcional

Para probar en un entorno de ensayo ejecuta `HOMELAB_RUST_METRICS=1 ./install.sh --tailscale` (omite --tailscale en modo LAN). El instalador conserva el recolector Docker existente. El proceso de caché carece de red y de acceso directo al socket Docker. Comprueba inventario, CPU, RAM, historial y un aviso de Discord.

Para volver al backend predeterminado ejecuta de nuevo el instalador sin HOMELAB_RUST_METRICS y con el modo de LAN o Tailscale habitual. Para detener solo el servicio de caché tras volver, usa `docker compose -f compose.yml -f compose.metrics-rust.yml stop metrics-cache`. Conserva los volúmenes del historial. No uses down -v. Consulta [el detalle del módulo](observabilidad/cache-rust/README.md).


## Métricas sin docker.sock en los contenedores

En Linux con systemd, ejecuta `./instalar-metricas-host.sh` y luego `HOMELAB_HOST_METRICS=1 ./install.sh --tailscale` (omite --tailscale en modo LAN). El servicio local del host publica el mismo protocolo filtrado que Monitor ya usa. El instalador retira el acceso directo al socket Docker de los contenedores activos de métricas al detener el recolector anterior. El servicio del host conserva acceso a Docker. Elige un único modo de métricas: host, Rust o predeterminado.

Verifica `systemctl status homelab-docker-metrics`, inventario, CPU, RAM, historial y un aviso de Discord. Al actualizar el código del recolector, repite el script de instalación del servicio. Para volver al modo predeterminado, repite el instalador sin HOMELAB_HOST_METRICS y, tras comprobar métricas, puedes detener la unidad del host con `sudo systemctl disable --now homelab-docker-metrics.service`.

## Servicio de acceso

Compose construye `acceso` como un binario Rust e incluye el formulario en la imagen. Se comunica con Nginx por la red interna `auth` y monta el mismo fichero TOTP con permiso de solo lectura. Las sesiones siguen viviendo en memoria y al recrear el contenedor se requiere iniciar sesión otra vez.

- La sesión dura 8 horas por defecto. Cámbialo con `ACCESO_SESION_HORAS` (de 1 a 168) en el `.env` de la raíz y repite el instalador. El botón **Cerrar sesión** del portal la revoca en todas las apps.
- Se acepta el código actual y el inmediatamente anterior, para que no falle si cambia mientras lo escribes. Cada código vale una sola vez.
- Tras 10 códigos erróneos en 15 minutos se bloquean los intentos hasta que pase la ventana. El formulario se envía solo al completar los seis dígitos y admite pegar el código con espacio. El servicio atiende hasta 32 conexiones concurrentes. Cada conexión dispone de hasta cuatro segundos para enviar las cabeceras y, en el login, otros cuatro segundos para enviar el formulario.

La construcción ejecuta las pruebas del backend. Con Rust instalado, puedes repetirlas desde la raíz con `cargo test --locked --manifest-path acceso/Cargo.toml`.
